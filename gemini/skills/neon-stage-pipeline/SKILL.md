---
name: neon-stage-pipeline
description: >-
  Orchestrate multi-branch stage pipelines under Antigravity Orchestrator (Neon/Argon)
  with custom non-self workflow subagents, linked git worktrees, and Claude-parity
  egress verification, Brier forecast resolution, and Coordinator Handoff output.
  Use when a user asks for multibranch staging, multi-stage branches, stage-pipeline,
  or multi-stage implementation in an Orchestrator (Neon) session.
---

# Neon Multi-Branch Stage Pipeline

Run Claude-compatible multi-branch stage pipelines (`stage-pipeline` +
`branching-stages`) inside Antigravity / Gemini Orchestrator (Neon/Argon)
without hitting `type_name="self"` plan-execute deadlocks or drifting from
Claude coordinator handoff expectations.

## When to use this vs. a single turn

- **2+ numbered stages**: Use this skill (`define_subagent` + `run_workflow`
  with linked worktrees under `.claude/worktrees/`).
- **1 small stage or fix**: Use a single Neon plan→execute turn directly inside a
  `worktree-start` worktree; `run_workflow` adds unnecessary subagent latency.

---

## Part 1: Ingress Transformation (Request → Neon `run_workflow`)

### 1. Planning turn checklist (before `exit_plan_mode`)

1. Scout the repo and parallel worktrees read-only (`git worktree list`) so
   stage numbers never collide with another active branch.
2. Check whether a deterministic 5-stage retro is due before authoring `NN`:

   ```bash
   python3 ~/.gemini/config/skills/neon-stage-pipeline/scripts/stage_translate.py check-retro --stage NN
   ```

3. Size verification compute and workflow model tiers using `N_IAS` (from
   `envelope stage-budget --prob <p>` when available):
   - **Tier 1 (`N_IAS = 1`, `p >= 0.95`)**: `model="flash"` or `"pro"` executor;
     single review pass (`model="flash"` or `"pro"`).
   - **Tier 2 (`N_IAS = 2`, `0.70 <= p < 0.95`)**: mandatory preflight check;
     `model="pro"` executor + `model="pro"` reviewer.
   - **Tier 3 (`N_IAS >= 3`, `p < 0.70`)**: decompose into smaller sub-stages
     or run candidate worktree trajectories.

### 2. Define non-self subagents before `run_workflow`

Under Orchestrator (Neon/Argon), `agent(..., type_name="self")` and
`model="inherit"` inherit the dual-model preset without a planning turn and
deadlock on `[plan review due]`. Before calling `run_workflow`, define three
dedicated custom subagents via `define_subagent`:

- `stage-executor` (`EnableWriteTools=True`, `EnableMCPTools=False`, `EnableSubagentTools=False`)
- `stage-reviewer` (`EnableWriteTools=True` so it can run `make check`/`test`, strictly read-only by contract, `EnableMCPTools=False`, `EnableSubagentTools=False`)
- `stage-forecast-resolver` (`EnableWriteTools=False`, `EnableMCPTools=False`, `EnableSubagentTools=False`)

Inside `run_workflow`, **every** `agent(...)` call MUST specify an explicit
`type_name` (never `"self"`) and an explicit single-model `model` (`"pro"` or
`"flash"`, never `"inherit"`), and use `workspace="inherit"` so Python manages
real linked git worktrees under `<repo>/.claude/worktrees/stage-<NN>-<slug>`.
See [workflow_template.py](./references/workflow_template.py).

### 3. Worktree & branch deletion rules

- Reserve each stage (`stage-NN-PROMPT.md` + `stage-NN-FORECAST.md`) on the
  integration branch BEFORE branching `stage-NN-<slug>`.
- Fast-forward merge `stage-NN-<slug>` into the integration worktree `WT`.
- Always delete merged stage branches from `WT` (`git -C "$WT" branch -d "$STAGE_BRANCH"`),
  NOT from `ROOT` (where `main` has not merged `WT` yet).

---

## Part 2: Egress Translation (Neon Output → Claude Pipeline Parity)

Neon's `run_workflow` returns structured JSON, not Claude's human/audit
artifacts. Run [stage_translate.py](./scripts/stage_translate.py) at each stage
boundary and at final hand-back to guarantee exact Claude parity:

1. **Mechanical read-only proof on `stage-reviewer`** (`verify-reviewer-readonly`):
   `define_subagent` grants `run_command` to let the reviewer run gates, so
   verify after review that `HEAD` and `git status` did not change:

   ```bash
   python3 ~/.gemini/config/skills/neon-stage-pipeline/scripts/stage_translate.py \
     verify-reviewer-readonly --worktree "$STAGE_WT" --expected-head "$EXECUTOR_SHA"
   ```

2. **Single-commit, allow-list, new-test-only, & REPORT contract** (`audit-report`):

   ```bash
   python3 ~/.gemini/config/skills/neon-stage-pipeline/scripts/stage_translate.py \
     audit-report --worktree "$STAGE_WT" --base-sha "$BASE_SHA" \
     --stage-branch "$STAGE_BRANCH" --report "docs/stages/stage-${NN}-REPORT.md" \
     --expected-subject "$EXPECTED_SUBJECT" \
     --allowlist-file "$STAGE_WT/docs/stages/stage-${NN}-PROMPT.md"
   ```

3. **Deterministic Brier math, `MD050`-safe resolved forecasts, & CSV ledger** (`resolve-forecast`):
   Replaces LLM arithmetic and automatically wraps bare dunders (`__init__.py`)
   in backticks so `markdownlint` `MD050` passes cleanly alongside `**bold**`:

   ```bash
   python3 ~/.gemini/config/skills/neon-stage-pipeline/scripts/stage_translate.py \
     resolve-forecast --forecast "$WT/docs/stages/forecasts/stage-${NN}-FORECAST.md" \
     --outcomes "$OUTCOMES_JSON" \
     --out "$WT/docs/stages/forecasts/stage-${NN}-FORECAST-RESOLVED.md" \
     --repo "$REPO_NAME" --stage "$NN"
   ```

4. **Claude-style Coordinator Handoff** (`render-handoff`):
   Formats per-stage commit SHAs, test counts, deviations worth human eyes,
   open questions, `fr-...` friction closures, and `worktree-ship` / `make push-stage`
   next steps:

   ```bash
   python3 ~/.gemini/config/skills/neon-stage-pipeline/scripts/stage_translate.py \
     render-handoff --summary-json "$SUMMARY_JSON" --integration-wt "$WT" --base-branch main
   ```
