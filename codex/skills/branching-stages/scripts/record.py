#!/usr/bin/env python3
"""Append one resolved prediction (or unmodeled pivot) to the global ledger.

Usage:
    record.py <project> <stage> <id> <category> <p> <outcome> <evidence> [why_missed]

    project     repo name (e.g. "myrepo")
    stage       stage number (e.g. "03")
    id          fc-NN-x for forecast predictions, pv-NN-x for unmodeled pivots
    category    taxonomy slug (spec-gap, hidden-coupling, dep-surprise, data-shape,
                env-tooling, perf, scope-growth, other)
    p           stated probability in [0,1], or "-" for unmodeled pivots
    outcome     1 | 0 | unresolved | invalid | unmodeled
    evidence    one-line verbatim quote of the resolving evidence
    why_missed  REQUIRED for unmodeled rows, forbidden otherwise:
                overlooked  (evidence existed but wasn't consulted)
                misweighted (considered, judged too unlikely to list)
                unknowable  (not knowable ex-ante)
                external    (the world changed mid-stage)

Horizon mode (one row per resolved forecast, for horizon-size tuning):
    record.py horizon <project> <kind> <stage> <size_stages> <size_days> [notes]

    kind         coarse repo-kind tag, reused across repos so rates transfer
                 (e.g. "mature-clj-solo", "greenfield-rust"); "-" if unsure
    stage        MUST match the <stage> value used on this forecast's
                 prediction rows — calibrate.py joins on (project, stage)
    size_stages  stages the horizon covered (integer, or "-")
    size_days    WORKING days actually spent inside the horizon (float,
                 half-day granularity is fine) — effort, never calendar
                 span, so rates transfer between occasionally-touched and
                 daily-driver repos

Brier is computed here: (p - outcome)^2 for scored outcomes (1/0); unmodeled
pivots are charged 1.0 (the implicit p=0 miss); unresolved/invalid rows carry
no score. Both files are append-only, cross-project:
    ~/Repos/AGENTS/branching-stages/ledger.csv     (override: $BRANCHING_STAGES_LEDGER)
    ~/Repos/AGENTS/branching-stages/horizons.csv   (always beside the ledger)
"""

import csv
import datetime
import os
import sys
from pathlib import Path

HEADER = ["date", "project", "stage", "id", "category", "p", "outcome", "brier", "why_missed", "evidence"]
HORIZON_HEADER = ["date", "project", "kind", "stage", "size_stages", "size_days", "notes"]
OUTCOMES = {"1", "0", "unresolved", "invalid", "unmodeled"}
WHY_MISSED = {"overlooked", "misweighted", "unknowable", "external"}
CATEGORIES = {
    "spec-gap", "hidden-coupling", "dep-surprise", "data-shape",
    "env-tooling", "perf", "scope-growth", "other",
}


def positive_float(raw: str, label: str) -> float:
    """Parse a positive numeric CLI argument without leaking a traceback."""
    try:
        value = float(raw)
    except ValueError:
        raise ValueError(f"{label} must be a positive number") from None
    if value <= 0:
        raise ValueError(f"{label} must be a positive number")
    return value


def probability(raw: str) -> float:
    """Parse a probability CLI argument without leaking a traceback."""
    try:
        value = float(raw)
    except ValueError:
        raise ValueError("p must be in [0,1] or '-'") from None
    if not 0.0 <= value <= 1.0:
        raise ValueError("p must be in [0,1] or '-'")
    return value


def ledger_path() -> Path:
    """Resolve the ledger location, honoring the test/override env var."""
    override = os.environ.get("BRANCHING_STAGES_LEDGER")
    return Path(override) if override else Path.home() / "Repos" / "AGENTS" / "branching-stages" / "ledger.csv"


def brier_for(p_raw: str, outcome: str) -> str:
    """Score one row: squared error for 1/0, the p=0 charge for unmodeled, else blank."""
    if outcome == "unmodeled":
        return "1.0"
    if outcome in ("1", "0") and p_raw != "-":
        return f"{(float(p_raw) - int(outcome)) ** 2:.4f}"
    return ""


def append_row(path: Path, header: list[str], row: list[str]) -> None:
    """Append one CSV row, writing the header first if the file is new."""
    path.parent.mkdir(parents=True, exist_ok=True)
    is_new = not path.exists()
    with path.open("a", newline="") as handle:
        writer = csv.writer(handle)
        if is_new:
            writer.writerow(header)
        writer.writerow(row)


def record_horizon(argv: list[str]) -> int:
    """Handle `record.py horizon ...`: one exposure row per resolved forecast."""
    if len(argv) not in (5, 6):
        print(__doc__, file=sys.stderr)
        return 2
    project, kind, stage, size_stages, size_days = argv[:5]
    notes = argv[5] if len(argv) == 6 else ""
    if size_stages != "-" and not size_stages.isdigit():
        print("record.py: size_stages must be a non-negative integer or '-'", file=sys.stderr)
        return 2
    try:
        positive_float(size_days, "size_days")
    except ValueError as error:
        print(f"record.py: {error}", file=sys.stderr)
        return 2
    path = ledger_path().with_name("horizons.csv")
    append_row(path, HORIZON_HEADER, [
        datetime.date.today().isoformat(),
        project, kind, stage, size_stages, size_days, notes,
    ])
    print(f"recorded horizon {project}/{stage} ({size_days}d) -> {path}")
    return 0


def main(argv: list[str]) -> int:
    if argv and argv[0] == "horizon":
        return record_horizon(argv[1:])
    if len(argv) not in (7, 8):
        print(__doc__, file=sys.stderr)
        return 2
    project, stage, row_id, category, p_raw, outcome, evidence = argv[:7]
    why_missed = argv[7] if len(argv) == 8 else ""
    if outcome not in OUTCOMES:
        print(f"record.py: outcome must be one of {sorted(OUTCOMES)}", file=sys.stderr)
        return 2
    if category not in CATEGORIES:
        print(f"record.py: category must be one of {sorted(CATEGORIES)}", file=sys.stderr)
        return 2
    if p_raw != "-":
        try:
            probability(p_raw)
        except ValueError as error:
            print(f"record.py: {error}", file=sys.stderr)
            return 2
    if outcome == "unmodeled" and why_missed not in WHY_MISSED:
        print(f"record.py: unmodeled rows require why_missed in {sorted(WHY_MISSED)}", file=sys.stderr)
        return 2
    if outcome != "unmodeled" and why_missed:
        print("record.py: why_missed only applies to unmodeled rows", file=sys.stderr)
        return 2

    path = ledger_path()
    append_row(path, HEADER, [
        datetime.date.today().isoformat(),
        project, stage, row_id, category, p_raw, outcome,
        brier_for(p_raw, outcome), why_missed, evidence,
    ])
    print(f"recorded {row_id} ({outcome}) -> {path}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
