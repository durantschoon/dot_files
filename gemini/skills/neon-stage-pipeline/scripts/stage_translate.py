#!/usr/bin/env python3
"""Claude-parity egress translator and mechanical checks for Neon multi-branch stages.

Stdlib-only helper used by the `neon-stage-pipeline` skill to enforce Claude
`stage-pipeline` + `branching-stages` invariants across Antigravity `run_workflow`
executions.
"""

from __future__ import annotations

import argparse
import csv
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import re
import subprocess
import sys
from typing import Any

REQUIRED_REPORT_SECTIONS = (
    "Result",
    "Executor",
    "Gates",
    "Requirement-to-test evidence",
    "Deviations",
    "Open questions",
)


def _git(wt: Path, *args: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        ["git", "-C", str(wt), *args],
        capture_output=True,
        text=True,
    )


def verify_reviewer_readonly(worktree: Path, expected_head: str) -> dict[str, Any]:
    """Verify the reviewer made zero edits or commits inside the stage worktree."""
    violations: list[str] = []
    st = _git(worktree, "status", "--porcelain")
    if st.returncode != 0:
        violations.append(f"git status failed: {st.stderr.strip()}")
    elif st.stdout.strip():
        violations.append(f"Reviewer dirtied worktree:\n{st.stdout.strip()}")

    hd = _git(worktree, "rev-parse", "HEAD")
    if hd.returncode != 0:
        violations.append(f"git rev-parse HEAD failed: {hd.stderr.strip()}")
    else:
        actual_head = hd.stdout.strip()
        if actual_head != expected_head.strip():
            violations.append(f"HEAD moved during review: expected {expected_head}, got {actual_head}")

    return {
        "ok": len(violations) == 0,
        "head": hd.stdout.strip() if hd.returncode == 0 else "",
        "violations": violations,
    }


def _parse_prompt_allowlist(prompt_path: Path) -> set[str]:
    """Extract file paths from the `## Allowed files` section of a PROMPT markdown file."""
    text = prompt_path.read_text(encoding="utf-8")
    m = re.search(r"^##\s+Allowed files\s*\n(.*?)(?=^##\s|\Z)", text, re.MULTILINE | re.DOTALL)
    if not m:
        return set()
    allowed: set[str] = set()
    for line in m.group(1).splitlines():
        item = re.match(r"^\s*-\s+`([^`]+)`", line)
        if item:
            allowed.add(item.group(1).strip())
    return allowed


def _extract_section_body(markdown_text: str, heading: str) -> str | None:
    """Return body text under `## <heading>` up to next `## `, or None if missing."""
    pattern = re.compile(rf"^##\s+{re.escape(heading)}\s*\n(.*?)(?=^##\s|\Z)", re.MULTILINE | re.DOTALL)
    m = pattern.search(markdown_text)
    if not m:
        return None
    return m.group(1).strip()


def audit_report(
    worktree: Path,
    base_sha: str,
    stage_branch: str,
    report_rel: str,
    expected_subject: str,
    allowlist_file: Path | None = None,
) -> dict[str, Any]:
    """Audit Claude single-commit, new-test-only, allow-list, and REPORT contracts."""
    violations: list[str] = []

    log_res = _git(worktree, "log", "--format=%H\t%s", f"{base_sha}..{stage_branch}")
    if log_res.returncode != 0:
        violations.append(f"git log failed: {log_res.stderr.strip()}")
        commits: list[str] = []
    else:
        commits = [ln for ln in log_res.stdout.splitlines() if ln.strip()]
        if len(commits) != 1:
            violations.append(
                f"Expected exactly 1 commit in {base_sha[:7]}..{stage_branch}, found {len(commits)}: {commits}"
            )
        else:
            subject = commits[0].split("\t", 1)[1] if "\t" in commits[0] else ""
            if subject != expected_subject:
                violations.append(
                    f"Commit subject mismatch: expected {expected_subject!r}, got {subject!r}"
                )

    diff_res = _git(worktree, "diff", "--name-only", f"{base_sha}..{stage_branch}")
    if diff_res.returncode != 0:
        violations.append(f"git diff --name-only failed: {diff_res.stderr.strip()}")
        changed_files: list[str] = []
    else:
        changed_files = [ln.strip() for ln in diff_res.stdout.splitlines() if ln.strip()]

    for path in changed_files:
        if path.startswith("test/") or path.startswith("tests/"):
            exists_at_base = _git(worktree, "cat-file", "-e", f"{base_sha}:{path}")
            if exists_at_base.returncode == 0:
                violations.append(f"Pre-existing test file modified: {path}")

    if allowlist_file is not None:
        allowed = _parse_prompt_allowlist(allowlist_file)
        if allowed:
            for path in changed_files:
                if path not in allowed:
                    violations.append(f"Path outside prompt Allowed files whitelist: {path}")

    report_path = worktree / report_rel
    if not report_path.is_file():
        violations.append(f"Missing stage REPORT file: {report_path}")
    else:
        report_text = report_path.read_text(encoding="utf-8")
        for sec in REQUIRED_REPORT_SECTIONS:
            body = _extract_section_body(report_text, sec)
            if body is None:
                violations.append(f"REPORT missing required section: ## {sec}")
            elif not body:
                violations.append(f"REPORT has empty section: ## {sec}")

    return {
        "ok": len(violations) == 0,
        "commit_count": len(commits),
        "changed_files": changed_files,
        "violations": violations,
    }


def sanitize_md050_dunders(text: str) -> str:
    """Wrap bare dunder tokens (like __init__.py) in backticks to satisfy MD050.

    Preserves fenced code blocks and existing inline backtick spans without
    double-backticking.
    """
    out_lines: list[str] = []
    in_fence = False
    bare_dunder_re = re.compile(r"[\w./-]*__[A-Za-z0-9]+__[\w./-]*")
    inline_code_re = re.compile(r"(`+[^`]*?`+)")

    for line in text.splitlines(keepends=True):
        stripped = line.lstrip()
        if stripped.startswith("```") or stripped.startswith("~~~"):
            in_fence = not in_fence
            out_lines.append(line)
            continue
        if in_fence:
            out_lines.append(line)
            continue

        parts = inline_code_re.split(line)
        rebuilt: list[str] = []
        for idx, part in enumerate(parts):
            if idx % 2 == 1:
                rebuilt.append(part)
            else:
                rebuilt.append(bare_dunder_re.sub(lambda m: f"`{m.group(0)}`", part))
        out_lines.append("".join(rebuilt))

    return "".join(out_lines)


def _parse_forecast_blocks(forecast_text: str) -> tuple[str, list[dict[str, Any]]]:
    """Parse horizon header and `## fc-...` prediction blocks from a forecast file."""
    lines = forecast_text.splitlines()
    horizon_lines: list[str] = []
    blocks: list[dict[str, Any]] = []
    current: dict[str, Any] | None = None

    for line in lines:
        hdr = re.match(r"^##\s+(fc-[\w-]+)\s*$", line)
        if hdr:
            if current is not None:
                blocks.append(current)
            current = {
                "id": hdr.group(1),
                "lines": [line],
                "category": "unknown",
                "p": None,
            }
            continue

        if current is None:
            horizon_lines.append(line)
        else:
            current["lines"].append(line)
            cat_m = re.match(r"^-\s+category:\s*(\S+)", line)
            if cat_m:
                current["category"] = cat_m.group(1).strip()
            p_m = re.match(r"^-\s+p:\s*([0-9]+(?:\.[0-9]+)?)", line)
            if p_m:
                current["p"] = float(p_m.group(1))

    if current is not None:
        blocks.append(current)

    for b in blocks:
        if b["p"] is None:
            raise ValueError(f"Forecast block {b['id']} is missing `- p: <float>`")

    return "\n".join(horizon_lines).rstrip(), blocks


def resolve_forecast(
    forecast_path: Path,
    outcomes_raw: str,
    out_path: Path,
    *,
    ledger_path: Path | None = None,
    repo_name: str = "envelope",
    stage_num: int | None = None,
    coverage_sweep: str = "",
) -> dict[str, Any]:
    """Resolve a sealed/plaintext forecast, compute exact Brier score, and write markdown."""
    outcomes_path = Path(outcomes_raw)
    if outcomes_path.exists() and outcomes_path.is_file():
        outcomes_data = json.loads(outcomes_path.read_text(encoding="utf-8"))
    else:
        outcomes_data = json.loads(outcomes_raw)

    if isinstance(outcomes_data, dict) and "outcomes" in outcomes_data and isinstance(outcomes_data["outcomes"], dict):
        sweep_from_json = outcomes_data.get("coverage_sweep", "")
        if not coverage_sweep and isinstance(sweep_from_json, str):
            coverage_sweep = sweep_from_json
        outcomes_map = outcomes_data["outcomes"]
    elif isinstance(outcomes_data, dict):
        outcomes_map = outcomes_data
    else:
        raise ValueError("Outcomes JSON must be an object mapping prediction IDs to outcomes")

    forecast_text = forecast_path.read_text(encoding="utf-8")
    header, blocks = _parse_forecast_blocks(forecast_text)
    if not blocks:
        raise ValueError(f"No `## fc-...` blocks found in {forecast_path}")

    resolved_sections: list[str] = [sanitize_md050_dunders(header)] if header else []
    brier_rows: list[str] = []
    brier_terms: list[float] = []
    hits = 0
    ledger_rows: list[list[Any]] = []
    now_iso = datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")

    for block in blocks:
        fid = block["id"]
        if fid not in outcomes_map:
            raise ValueError(f"Missing outcome for prediction {fid}")
        entry = outcomes_map[fid]
        if isinstance(entry, dict):
            outcome = entry.get("outcome")
            evidence = str(entry.get("evidence", "")).strip()
        else:
            outcome = entry
            evidence = ""

        if isinstance(outcome, bool) or outcome not in (0, 1):
            raise ValueError(f"Outcome for {fid} must be integer 0 or 1, got {outcome!r}")

        p = float(block["p"])
        term = (p - outcome) ** 2
        brier_terms.append(term)
        if outcome == 1:
            hits += 1

        block_lines = [sanitize_md050_dunders(ln) for ln in block["lines"] if ln.strip() or ln == ""]
        while block_lines and block_lines[-1] == "":
            block_lines.pop()
        ev_text = sanitize_md050_dunders(evidence) if evidence else "recorded at review"
        block_lines.append(f"- outcome: {outcome} — {ev_text}")
        resolved_sections.append("\n".join(block_lines))

        brier_rows.append(f"| `{fid}` | {block['category']} | {p:.2f} | {outcome} | {term:.6f} |")
        ledger_rows.append([now_iso, repo_name, stage_num if stage_num is not None else "", fid, block["category"], f"{p:.4f}", outcome, f"{term:.6f}"])

    mean_brier = round(sum(brier_terms) / len(brier_terms), 6)

    sweep_body = sanitize_md050_dunders(coverage_sweep.strip()) or (
        f"{hits} of {len(blocks)} predictions scored 1. Deviations and open questions checked against sealed predictions."
    )
    resolved_sections.append(f"## Coverage sweep\n\n{sweep_body}")

    table_lines = [
        "## Brier calculation",
        "",
        "| ID | Category | p | Outcome | (p - outcome)^2 |",
        "| --- | --- | --- | --- | --- |",
        *brier_rows,
        "",
        f"Mean stage Brier score: **{mean_brier:.6f}** ({hits}/{len(blocks)} hits).",
    ]
    resolved_sections.append("\n".join(table_lines))

    rendered = "\n\n".join(resolved_sections).rstrip() + "\n"
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text(rendered, encoding="utf-8")

    if ledger_path is not None:
        ledger_path.parent.mkdir(parents=True, exist_ok=True)
        write_header = not ledger_path.exists() or ledger_path.stat().st_size == 0
        with ledger_path.open("a", newline="", encoding="utf-8") as fh:
            writer = csv.writer(fh)
            if write_header:
                writer.writerow(["timestamp", "repo", "stage", "id", "category", "p", "outcome", "brier_term"])
            writer.writerows(ledger_rows)

    return {
        "brier_score": mean_brier,
        "hits": hits,
        "total": len(blocks),
        "out": str(out_path),
    }


def check_retro(stage_num: int) -> dict[str, Any]:
    """Return whether deterministic 5-stage retro is due before authoring `stage_num`."""
    required = stage_num > 0 and (stage_num % 5 == 0)
    return {
        "stage": stage_num,
        "retro_required": required,
        "window_start": max(1, stage_num - 5),
        "window_end": max(0, stage_num - 1),
    }


def render_handoff(summary_json_path: Path, integration_wt: Path, base_branch: str) -> str:
    """Render a Claude-style Coordinator Handoff markdown report."""
    data = json.loads(summary_json_path.read_text(encoding="utf-8"))
    stages = data.get("stages", []) if isinstance(data, dict) else []

    branch_res = _git(integration_wt, "branch", "--show-current")
    branch_name = branch_res.stdout.strip() if branch_res.returncode == 0 else "unknown"
    log_res = _git(integration_wt, "log", "--oneline", f"{base_branch}..HEAD")
    commit_lines = log_res.stdout.strip() if log_res.returncode == 0 else "(git log unavailable)"

    lines = [
        f"# Coordinator Handoff — `{branch_name}`",
        "",
        f"- **Integration worktree:** `{integration_wt}`",
        f"- **Base branch:** `{base_branch}`",
        "",
        "## Stage Summary",
        "",
        "| Stage | Commit | Verdict | Tests | Brier | Hits |",
        "| --- | --- | --- | --- | --- | --- |",
    ]

    deviations_all: list[str] = []
    open_qs_all: list[str] = []
    friction_all: list[str] = []

    for st in stages:
        num = st.get("stage", "?")
        commit = st.get("commit", "?")
        verdict = st.get("verdict", "MECHANICALLY CLEAN")
        b_tests = st.get("baseline_tests", "?")
        f_tests = st.get("final_tests", st.get("tests", "?"))
        brier = st.get("brier", "?")
        hits = st.get("hits", "?")
        lines.append(f"| Stage {num} | `{commit}` | {verdict} | {b_tests} -> {f_tests} | {brier} | {hits} |")
        for d in st.get("deviations") or []:
            deviations_all.append(f"- **Stage {num}:** {d}")
        for q in st.get("open_questions") or []:
            open_qs_all.append(f"- **Stage {num}:** {q}")
        for fid in st.get("friction_ids") or []:
            friction_all.append(f"- `{fid}` (closed in Stage {num})")

    lines.extend(["", "## Deviations Worth Human Eyes", ""])
    lines.extend(deviations_all or ["- None."])

    lines.extend(["", "## Open Questions (Next Stage Backlog)", ""])
    lines.extend(open_qs_all or ["- None."])

    if friction_all:
        lines.extend(["", "## Friction Row Closures", ""])
        lines.extend(friction_all)

    lines.extend(
        [
            "",
            f"## Commits (`{base_branch}..HEAD`)",
            "",
            "```text",
            commit_lines,
            "```",
            "",
            "## Next Steps (Coordinator / Human)",
            "",
            "1. Review and run `worktree-ship` to merge into `" + base_branch + "` and clean up the worktree.",
            "2. If this branch envelopes a submodule, run `make push-stage` after review.",
            "3. Push a Herdr alert when handing back: `herdr notification show \"Stages complete\" --body \"...\" --sound done`.",
        ]
    )
    return "\n".join(lines) + "\n"


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Claude-parity stage translation tools")
    sub = parser.add_subparsers(dest="cmd", required=True)

    p_ro = sub.add_parser("verify-reviewer-readonly")
    p_ro.add_argument("--worktree", required=True)
    p_ro.add_argument("--expected-head", required=True)

    p_audit = sub.add_parser("audit-report")
    p_audit.add_argument("--worktree", required=True)
    p_audit.add_argument("--base-sha", required=True)
    p_audit.add_argument("--stage-branch", required=True)
    p_audit.add_argument("--report", required=True)
    p_audit.add_argument("--expected-subject", required=True)
    p_audit.add_argument("--allowlist-file", default=None)

    p_fc = sub.add_parser("resolve-forecast")
    p_fc.add_argument("--forecast", required=True)
    p_fc.add_argument("--outcomes", required=True)
    p_fc.add_argument("--out", required=True)
    p_fc.add_argument("--ledger", default=os.environ.get("BRANCHING_STAGES_LEDGER", ""))
    p_fc.add_argument("--repo", default="envelope")
    p_fc.add_argument("--stage", type=int, default=None)
    p_fc.add_argument("--coverage-sweep", default="")

    p_retro = sub.add_parser("check-retro")
    p_retro.add_argument("--stage", type=int, required=True)

    p_ho = sub.add_parser("render-handoff")
    p_ho.add_argument("--summary-json", required=True)
    p_ho.add_argument("--integration-wt", required=True)
    p_ho.add_argument("--base-branch", default="main")

    args = parser.parse_args(argv)

    if args.cmd == "verify-reviewer-readonly":
        res = verify_reviewer_readonly(Path(args.worktree), args.expected_head)
        print(json.dumps(res, indent=2))
        return 0 if res["ok"] else 1

    if args.cmd == "audit-report":
        allow_p = Path(args.allowlist_file) if args.allowlist_file else None
        res = audit_report(
            Path(args.worktree),
            args.base_sha,
            args.stage_branch,
            args.report,
            args.expected_subject,
            allow_p,
        )
        print(json.dumps(res, indent=2))
        return 0 if res["ok"] else 1

    if args.cmd == "resolve-forecast":
        ledger_p = Path(args.ledger) if args.ledger else None
        res = resolve_forecast(
            Path(args.forecast),
            args.outcomes,
            Path(args.out),
            ledger_path=ledger_p,
            repo_name=args.repo,
            stage_num=args.stage,
            coverage_sweep=args.coverage_sweep,
        )
        print(json.dumps(res, indent=2))
        return 0

    if args.cmd == "check-retro":
        print(json.dumps(check_retro(args.stage), indent=2))
        return 0

    if args.cmd == "render-handoff":
        print(
            render_handoff(
                Path(args.summary_json),
                Path(args.integration_wt),
                args.base_branch,
            ),
            end="",
        )
        return 0

    return 1


if __name__ == "__main__":
    sys.exit(main())
