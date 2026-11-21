"""Reference `run_workflow` script template for Neon multi-branch staging.

Prerequisites before calling `run_workflow`:
1. Call `define_subagent` for `stage-executor`, `stage-reviewer`, and
   `stage-forecast-resolver` (non-self subagent types).
2. Reserve your feature integration worktree (`WT`) first via `worktree-start`.
"""

from __future__ import annotations

import json
import subprocess
from pathlib import Path

ROOT = Path("/path/to/repo")
WT = ROOT / ".claude/worktrees/feature-branch"
TRANSLATE = Path.home() / ".gemini/config/skills/neon-stage-pipeline/scripts/stage_translate.py"

EXECUTOR_SCHEMA = {
    "type": "object",
    "properties": {
        "status": {"type": "string", "enum": ["COMMITTED", "BLOCKED"]},
        "commit_sha": {"type": "string"},
        "baseline_tests": {"type": "integer"},
        "final_tests": {"type": "integer"},
        "deviations": {"type": "array", "items": {"type": "string"}},
        "open_questions": {"type": "array", "items": {"type": "string"}},
        "notes": {"type": "string"},
    },
    "required": [
        "status",
        "commit_sha",
        "baseline_tests",
        "final_tests",
        "deviations",
        "open_questions",
        "notes",
    ],
}

REVIEWER_SCHEMA = {
    "type": "object",
    "properties": {
        "verdict": {"type": "string", "enum": ["MECHANICALLY CLEAN", "DEFECTS"]},
        "defects": {"type": "array", "items": {"type": "string"}},
        "gate_pass": {"type": "boolean"},
        "test_count": {"type": "integer"},
        "summary": {"type": "string"},
    },
    "required": ["verdict", "defects", "gate_pass", "test_count", "summary"],
}

OUTCOMES_SCHEMA = {
    "type": "object",
    "properties": {
        "outcomes": {"type": "object"},
        "coverage_sweep": {"type": "string"},
    },
    "required": ["outcomes", "coverage_sweep"],
}


def run_cmd(cmd: list[str], cwd: Path) -> str:
    res = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True)
    if res.returncode != 0:
        raise RuntimeError(f"Command failed ({res.returncode}): {' '.join(cmd)}\n{res.stderr}")
    return res.stdout.strip()


STAGES: list[dict[str, str | int]] = []  # Populate per-stage prompt/forecast/model_tier


summary_rows = []
for spec in STAGES:
    num = int(spec["num"])
    slug = str(spec["slug"])
    commit_msg = str(spec["commit_msg"])
    model_tier = str(spec.get("model_tier", "pro"))

    phase(f"Stage {num}")
    prompt_rel = f"docs/stages/stage-{num}-PROMPT.md"
    forecast_rel = f"docs/stages/forecasts/stage-{num}-FORECAST.md"
    resolved_rel = f"docs/stages/forecasts/stage-{num}-FORECAST-RESOLVED.md"

    if (WT / resolved_rel).exists():
        continue

    base_sha = run_cmd(["git", "rev-parse", "HEAD"], WT)
    stage_branch = f"stage-{num}-{slug}"
    stage_wt = ROOT / ".claude/worktrees" / stage_branch
    run_cmd(["git", "-C", str(ROOT), "worktree", "add", "-b", stage_branch, str(stage_wt), base_sha], ROOT)

    exec_res = await agent(
        f"Execute {stage_wt}/{prompt_rel} inside {stage_wt} and call finish.",
        schema=EXECUTOR_SCHEMA,
        role=f"Stage {num} Executor",
        type_name="stage-executor",
        workspace="inherit",
        model=model_tier,
    )
    if exec_res["status"] == "BLOCKED":
        raise RuntimeError(f"Stage {num} BLOCKED: {exec_res['notes']}")

    rev_res = await agent(
        f"Mechanically review {stage_wt} ({base_sha}..{stage_branch}) against {prompt_rel}.",
        schema=REVIEWER_SCHEMA,
        role=f"Stage {num} Reviewer",
        type_name="stage-reviewer",
        workspace="inherit",
        model=model_tier,
    )

    # Egress translation checks: prove reviewer stayed read-only and REPORT meets Claude contract
    run_cmd(
        ["python3", str(TRANSLATE), "verify-reviewer-readonly", "--worktree", str(stage_wt), "--expected-head", exec_res["commit_sha"]],
        WT,
    )
    run_cmd(
        [
            "python3", str(TRANSLATE), "audit-report",
            "--worktree", str(stage_wt), "--base-sha", base_sha,
            "--stage-branch", stage_branch, "--report", f"docs/stages/stage-{num}-REPORT.md",
            "--expected-subject", commit_msg, "--allowlist-file", str(stage_wt / prompt_rel),
        ],
        WT,
    )

    if rev_res["verdict"] != "MECHANICALLY CLEAN" or not rev_res["gate_pass"]:
        raise RuntimeError(f"Stage {num} defects: {rev_res['defects']}")

    run_cmd(["git", "merge", "--ff-only", stage_branch], WT)
    run_cmd(["git", "-C", str(ROOT), "worktree", "remove", str(stage_wt)], ROOT)
    run_cmd(["git", "branch", "-d", stage_branch], WT)

    outcomes = await agent(
        f"Extract binary 0/1 outcomes and evidence for {forecast_rel} from stage-{num}-REPORT.md.",
        schema=OUTCOMES_SCHEMA,
        role=f"Stage {num} Forecast Analyst",
        type_name="stage-forecast-resolver",
        workspace="inherit",
        model="flash",
    )
    fc_json = json.loads(
        run_cmd(
            [
                "python3", str(TRANSLATE), "resolve-forecast",
                "--forecast", str(WT / forecast_rel),
                "--outcomes", json.dumps(outcomes),
                "--out", str(WT / resolved_rel),
                "--stage", str(num),
            ],
            WT,
        )
    )
    run_cmd(["git", "rm", forecast_rel], WT)
    run_cmd(["git", "add", resolved_rel], WT)
    run_cmd(["git", "commit", "-m", f"docs: close stage {num} forecast"], WT)

    summary_rows.append(
        {
            "stage": num,
            "commit": run_cmd(["git", "rev-parse", "--short", "HEAD"], WT),
            "verdict": rev_res["verdict"],
            "baseline_tests": exec_res["baseline_tests"],
            "final_tests": exec_res["final_tests"],
            "brier": fc_json["brier_score"],
            "hits": f"{fc_json['hits']}/{fc_json['total']}",
            "deviations": exec_res["deviations"],
            "open_questions": exec_res["open_questions"],
        }
    )

print(json.dumps({"stages": summary_rows}, indent=2))
