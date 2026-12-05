---
name: branching-stages
description: Add sealed, probabilistic branch forecasts and calibration to a staged implementation pipeline. Use when the user asks to set up branching stages, forecast likely pivots, seal or resolve a stage forecast, score predictions, audit forecast coverage, or produce a calibration report.
---

# Branching stages (coordinator)

This skill extends the Codex `stage-pipeline` skill. Load and follow that skill for
stage prompts, executor delegation, worktrees, review, merge, and retros. This file
adds only the forecasting layer. Resolve helper script paths relative to this
`SKILL.md`; do not assume a fixed installation directory.

Stage identity and command labels are inherited from `stage-pipeline`: establish
the same zero-padded `CURRENT_STAGE` before forecasting, retain it through
resolution, and ensure forecast commands visibly print `[stage-NN]`. The stage
label is audit context only; it does not widen command approvals or bypass a
protected filesystem boundary.

Model routing is also inherited from `stage-pipeline`. Forecast authoring and
forecast resolution/evaluation use the resolved `frontier` model. At startup,
print the backend-to-model table from the shared machine-local registry and
flag missing or stale entries for user update. Do not put mappings such as
`codex -> sol` or `claude -> fable` in repository files; those are provider and
machine-specific aliases that belong in the registry.

**Why sealed.** Two contamination risks: an executor who can read the forecast makes it
self-fulfilling, and a coordinator who re-reads their own forecast anchors the review.
So each forecast is committed gzip+base64 sealed, with a sha256 of the plaintext as the
commitment, BEFORE the stage launches — the git commit timestamp proves the prediction
preceded the evidence — and is unsealed only after the merge verdict.

**Two metrics, not one.** *Calibration*: when you say 70%, does it happen ~70% of the
time (Brier score)? *Coverage*: what fraction of pivots that actually occurred were in
the branch tree at all? The pivots that hurt are usually the unmodeled ones, so logging
them is a mandatory checklist step, never a judgment call.

## First use in a repo: scaffold the envelope

1. Run the `stage-pipeline` scaffold if `docs/stages/` does not exist.
2. Create `docs/stages/forecasts/README.md` stating the convention:
   `stage-NN-FORECAST.sealed` + `.sha256` are committed before stage NN launches and
   MUST NOT be unsealed until stage NN is merged or abandoned; after resolution,
   `stage-NN-FORECAST-RESOLVED.md` (readable, outcome-annotated) is committed beside
   the stage REPORT.
3. Ensure the repo root has a `MODELS.md` with a `## Pipeline agents` section — create
   the file if missing, append the section if the file exists (never overwrite existing
   content):

   ```markdown
   ## Pipeline agents

   | role     | agent          | notes                          |
   |----------|----------------|--------------------------------|
   | executor | stage-executor | implements one stage; worktree |
   ```

   At launch time, resolve the executor agent name from this table instead of
   hard-coding `stage-executor` — this is how a repo points the pipeline at a
   different agent. Do not encode machine-specific model choices in repository files.
4. Run the goal-charter interview (section below) if repo direction is at all
   ambiguous, and commit `docs/stages/forecasts/CHARTER.md` with the scaffold.
5. Commit the scaffold before authoring stage 01. The global ledger lives at
   `~/Repos/AGENTS/branching-stages/ledger.csv` by default (scripts create it on first
   append). `BRANCHING_STAGES_LEDGER` may select a shared or migrated ledger.

## Goal charter (initial interview)

Forecasts are conditioned on a stated goal; without one, a later change of
direction is indistinguishable from a bad prediction. So before the first
forecast in a repo — and whenever direction feels ambiguous — interview the
user with the available structured input tool in interactive sessions, or concise
plain questions otherwise, on:
the destination milestone and its observable done-condition, explicit
non-goals, the quality bar (which gates are sacred), appetite/timebox, and any
known unknowns they are already worried about. Record the answers VERBATIM in
`docs/stages/forecasts/CHARTER.md` — unsealed, committed, dated. Amendments are
append-only with dates (never rewrite an answer; add a dated superseding entry).

Scoring against the charter — the shield has edges:

- A pivot that CONTRADICTS a recorded answer (the goalposts moved): void the
  affected predictions as `invalid` (evidence cites the amendment) and log the
  pivot as unmodeled `external`. It does not count against calibration or
  reducible coverage.
- A pivot in territory the charter is SILENT on because the question was never
  asked: that is an elicitation failure — log `overlooked`, and the retro fix
  is adding the question to this interview list, not excusing the miss.
- A FORESEEABLE change of the user's mind is fair game: forecast it like any
  other branch (usually `scope-growth`). The charter shields scores only from
  goal moves that genuinely contradict what was recorded, never from failing
  to anticipate a predictable one.

## Per-stage loop (delta on the stage-pipeline loop)

1. **Author** the stage prompt per `stage-pipeline`. The prompt must never mention
   forecasts, branches, or probabilities.
2. **Forecast.** First run `scripts/calibrate.py` — its per-category posteriors are
   your prior anchors. Then write `docs/stages/forecasts/stage-NN-FORECAST.md` —
   first line the horizon declaration (see Planning horizon), then 2–5 predictions:

   ```markdown
   ## fc-NN-a
   - category: hidden-coupling      # from the taxonomy below
   - observation: "The snapshot writer turns out to also be invoked from the CLI path"
   - p: 0.35                        # anchor: hidden-coupling posterior 0.42 (n=12); lowered because …
   - resolves: at stage NN review, from the caller diff and REPORT deviations
   - if-true: <one-paragraph branch plan Y>
   - if-false: <one-paragraph plan Z — often "continue to the planned stage NN+1">
   ```

   Rules: the observation is falsifiable and names its resolution point; state the
   prior anchor and why you adjusted; branch plans are paragraphs, not pre-written
   prompts — plans decay, the value is fork *detection*.

   **Bounding rule** — the hard part is listing only the likely forks, not
   enumerating the tail. List a branch only if BOTH hold: p is roughly in
   [0.15, 0.85], and the if-true plan differs materially from the if-false plan.
   Near-certainties are constraints — put them in the stage prompt. The long tail
   is what the unmodeled sweep exists for; the why-missed data tunes this
   threshold over time (frequent `misweighted` misses mean you are bounding too
   tightly — lower the listing bar; frequent `overlooked` misses mean a scouting
   step is missing, fix the checklist, not the threshold).
3. **Seal**: `scripts/seal.sh docs/stages/forecasts/stage-NN-FORECAST.md` (emits
   `.sealed` + `.sha256`, deletes the plaintext). Commit the sealed pair in the SAME
   commit as the stage prompt.
4. **Launch / review / merge** exactly per `stage-pipeline` (executor agent from
   MODELS.md). Do not unseal during review.
5. **Resolve** — only after the merge (or abandon) verdict:
   `scripts/unseal.sh docs/stages/forecasts/stage-NN-FORECAST.sealed` (verifies the
   hash, writes `-RESOLVED.md`). Then, per prediction, annotate the resolved file with
   outcome `1 | 0 | unresolved | invalid` plus a one-line evidence quote (file:line,
   gate output, or REPORT line — never vibes). THEN the coverage sweep: list every
   pivot/deviation/branch that actually occurred this stage (REPORT Deviations + your
   own review notes), check each first against CHARTER.md amendments (charter
   contradictions void predictions as `invalid` and log `external` — see Goal
   charter), then match the rest against the predictions; every unmatched pivot is
   logged as `unmodeled` with a category AND a why-missed reason — `overlooked`
   (evidence existed, wasn't consulted), `misweighted` (considered, judged too
   unlikely to list), `unknowable` (not knowable ex-ante), `external` (world changed
   mid-stage). Append every row:

   ```bash
   scripts/record.py <project> <stage> fc-NN-a <category> <p> <outcome> "<evidence>"
   scripts/record.py <project> <stage> pv-NN-a <category> -   unmodeled "<evidence>" misweighted
   ```

   Finally, one horizon row per resolved forecast (this is what horizon tuning
   feeds on — `<stage>` must match the prediction rows' stage/slug, `<kind>` is a
   coarse repo-kind tag reused across repos, size in stages covered and WORKING
   days actually spent — effort, never calendar span):

   ```bash
   scripts/record.py horizon <project> <kind> <stage> <size_stages> <size_days> "<notes>"
   ```

   Commit the annotated `-RESOLVED.md` beside the stage REPORT.
6. **Retro** every 5 stages (stage-pipeline rule): additionally run
   `scripts/calibrate.py` and write one calibration takeaway into the repo's
   Coordinator practices (e.g. "hidden-coupling over-forecast by 18 points — anchor
   lower"), in the same commit as the new prompt. Treat the why-missed breakdown as
   the action list: `overlooked` → add the missing scouting step to the prompt
   template or practices; `misweighted` → adjust the bounding threshold;
   `unknowable`/`external` → accept as the coverage floor. Recurring charter
   amendments of the same type → add a standing question to the goal-charter
   interview list.

## Planning horizon

Every forecast declares its horizon, and picking it is a directive, not a vibe:

1. **Sketch the whole route first.** Before forecasting, write a coarse
   start-to-finish stage map (one line per expected stage; if the work has no
   finish, define an observable milestone). Downstream branch points are only
   visible from the full route — this sketch is unsealed and lives in the repo's
   normal planning docs.
2. **Detail-forecast only up to a resolvable milestone, and make it substantial.**
   Size the milestone so ~3–6 pivot events are expected inside it (empirically:
   about 3–5 stages, or roughly a week of freeform work). Too small → near-zero
   pivot events, probabilities pinned at the rails, coverage trivially 100%, no
   calibration signal. Too large → predictions in the tail are conditioned on
   unresolved branches, so misses measure plan decay, not judgment. The unit is
   always WORKING days actually spent (half-day granularity), never calendar
   span — that consistency is what makes rates comparable across repos; the
   horizon SIZE stays milestone-aligned and variable, since exposure
   normalization handles the rest.
   For a milestone that will outlive ~10 working days, roll the forecast
   instead of stretching one seal across it: at the cadence boundary, resolve
   every prediction that is resolvable, record the horizon row for the elapsed
   chunk, and reseal fresh predictions for the remainder. Rolling keeps
   measurement on a steady cadence without cutting resolutions off mid-stage.
3. **Declare it in the sealed forecast's first line**:
   `horizon: <milestone with an observable done-condition>`. The resolution
   sweep covers every pivot inside that horizon and nothing beyond it.
4. **Deeper branches are conditional predictions.** A prediction past a branch
   point carries `given: fc-NN-x=1` (or `=0`). Score it only if its conditioning
   path was realized; otherwise record outcome `invalid` — an unactivated path
   is neither a hit nor a miss.
5. **After a few resolved forecasts, size from the measured rate, not the
   heuristic.** `calibrate.py`'s Horizon tuning table estimates pivots/day per
   repo kind and prints the recommended horizon (`~4.5 pivots ÷ rate`); use that
   number for the matching kind, and shrink regardless of it when the decay
   column (unresolved + invalid share) exceeds ~⅓. Tag repos with a small,
   reused vocabulary of kinds (e.g. `mature-clj-solo`, `greenfield-rust`) —
   rates transfer within a kind, so more distinct tags means slower learning.

## Freeform mode (no executor)

The same layer works when the user will do the work themselves rather than launch
stage executors: "forecast the next stretch of work" instead of a numbered stage.
Author the forecast against the stated goal, seal and commit it (note the seal
commit SHA in the commit message), and stop — no stage prompt, no launch. When the
user returns ("resolve the forecast", "how did the predictions do"), unseal and run
the resolution step using `git log --oneline --stat <seal-commit>..HEAD` and the
diffs since the seal as the evidence base for both the per-prediction outcomes and
the unmodeled sweep. Use the goal name in place of a stage number in ids
(`fc-<slug>-a`) and pass the branch/goal slug as `<stage>` to `record.py`. Everything
else — bounding rule, why-missed, ledger, retro takeaways — is identical.

## Category taxonomy

Closed-ish; extend only deliberately and ledger-wide, since categories are the unit
that transfers across projects:

`spec-gap` · `hidden-coupling` · `dep-surprise` · `data-shape` · `env-tooling` ·
`perf` · `scope-growth` · `other`

## Scoring

Brier = (p − outcome)²; lower is better; 0.25 is the score of always saying 50%.
`calibrate.py` reports: per-decade calibration (stated vs empirical vs Jeffreys
posterior), per-category base rates among predictions plus unmodeled counts (the prior
anchors for the next forecast), overall Brier, **inclusive Brier** (unmodeled pivots
charged as p=0 misses, i.e. Brier 1.0 — the honesty tax on an incomplete tree), and
**coverage** = true-predictions / (true-predictions + unmodeled).

## Honesty guardrails

The same model predicts and grades, so: every outcome carries a verbatim evidence
quote; the resolved plaintext is committed where the user can audit it; the unmodeled
sweep is mandatory; `unseal.sh` hard-fails on a commitment-hash mismatch.
