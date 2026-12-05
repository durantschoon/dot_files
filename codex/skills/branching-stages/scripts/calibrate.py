#!/usr/bin/env python3
"""Calibration report over the global branching-stages ledger.

Run BEFORE authoring a forecast (the per-category posteriors are your prior
anchors) and at every 5-stage retro. Reads the append-only ledger written by
record.py:
    ~/Repos/AGENTS/branching-stages/ledger.csv   (override: $BRANCHING_STAGES_LEDGER)

Reports:
  - overall Brier (scored predictions) and inclusive Brier (unmodeled pivots
    charged as p=0 misses)
  - coverage: fraction of realized pivots that were forecast at all
  - calibration by stated-probability decade: stated mean vs empirical
    frequency vs Beta-Jeffreys posterior mean
  - per-category: prediction hit rate with Jeffreys posterior (the prior
    anchor for the next forecast) plus unmodeled-pivot counts
  - unmodeled pivots by why-missed reason: overlooked/misweighted are
    reducible (fix the process or the listing threshold); unknowable/external
    are the irreducible floor of coverage
  - horizon tuning (when horizons.csv has rows): per repo-kind pivot rate
    (Gamma-Poisson posterior over realized pivots / exposure days) and the
    recommended horizon size that yields the ~4.5-pivot target, with a
    plan-decay tripwire (high unresolved+invalid share -> shrink regardless)

All posteriors use the Jeffreys prior Beta(0.5, 0.5) so small samples stay
sane. Note the category posteriors are rates among *predicted* events, so
they are conditioned on you having suspected the pivot — treat them as
anchors, not base rates of the world.
"""

import csv
import os
import sys
from collections import defaultdict
from pathlib import Path


def ledger_path() -> Path:
    """Resolve the ledger location, honoring the test/override env var."""
    override = os.environ.get("BRANCHING_STAGES_LEDGER")
    return Path(override) if override else Path.home() / "Repos" / "AGENTS" / "branching-stages" / "ledger.csv"


def load_rows(path: Path) -> list[dict]:
    """Read all ledger rows as dicts; empty list if the ledger doesn't exist yet."""
    if not path.exists():
        return []
    with path.open(newline="") as handle:
        return list(csv.DictReader(handle))


def jeffreys_mean(hits: int, total: int) -> float:
    """Posterior mean of Beta(hits + 0.5, misses + 0.5)."""
    return (hits + 0.5) / (total + 1.0)


def decade_of(p: float) -> str:
    """Bucket a probability into its decade label, e.g. 0.35 -> '30-40%'."""
    low = min(int(p * 10), 9) * 10
    return f"{low}-{low + 10}%"


TARGET_PIVOTS = 4.5  # midpoint of the 3-6 pivots-per-forecast sweet spot


def horizon_report(rows: list[dict], horizons: list[dict]) -> None:
    """Estimate pivot rates per repo kind and recommend horizon sizes.

    Joins each horizon row to its forecast's ledger rows on (project, stage).
    Realized pivots = hits + unmodeled; exposure = size_days. Rate posterior is
    Gamma-Poisson with a Jeffreys-ish Gamma(0.5, ~0) prior: (pivots + 0.5) / days.
    """
    by_forecast = defaultdict(list)
    for row in rows:
        by_forecast[(row["project"], row["stage"])].append(row)

    print("\nHorizon tuning (target ~4-5 pivots per forecast):")
    print(f"  {'kind':>18} {'n':>3} {'days':>6} {'pivots':>7} {'rate/day':>9} "
          f"{'rec days':>9} {'decay':>6}")
    by_kind = defaultdict(list)
    for horizon in horizons:
        kind = horizon["kind"] if horizon["kind"] not in ("", "-") else horizon["project"]
        by_kind[kind].append(horizon)
    for kind in sorted(by_kind):
        group = by_kind[kind]
        days = sum(float(h["size_days"]) for h in group)
        joined = [r for h in group for r in by_forecast.get((h["project"], h["stage"]), [])]
        pivots = sum(1 for r in joined if r["outcome"] in ("1", "unmodeled"))
        undecided = sum(1 for r in joined if r["outcome"] in ("unresolved", "invalid"))
        rate = (pivots + 0.5) / days if days else 0.0
        rec = TARGET_PIVOTS / rate if rate else float("inf")
        decay = undecided / len(joined) if joined else 0.0
        flag = "  <- high decay: shrink the horizon" if decay > 0.33 else ""
        note = "  (no matched predictions — check stage/slug join keys)" if not joined else ""
        print(f"  {kind:>18} {len(group):>3} {days:>6.1f} {pivots:>7} {rate:>9.2f} "
              f"{rec:>9.1f} {decay:>6.0%}{flag}{note}")


def report(rows: list[dict]) -> None:
    """Print the full calibration report for the given ledger rows."""
    scored = [r for r in rows if r["outcome"] in ("1", "0") and r["p"] not in ("", "-")]
    unmodeled = [r for r in rows if r["outcome"] == "unmodeled"]
    unresolved = [r for r in rows if r["outcome"] in ("unresolved", "invalid")]

    if not scored and not unmodeled:
        print("Ledger has no scored rows yet — anchor on judgment and start accumulating.")
        return

    briers = [(float(r["p"]) - int(r["outcome"])) ** 2 for r in scored]
    hits = sum(int(r["outcome"]) for r in scored)
    n_scored, n_unmodeled = len(scored), len(unmodeled)

    print(f"Scored predictions: {n_scored}   unmodeled pivots: {n_unmodeled}"
          f"   unresolved/invalid: {len(unresolved)}")
    if briers:
        print(f"Overall Brier: {sum(briers) / len(briers):.3f}   (0.25 = always saying 50%)")
    if n_scored + n_unmodeled:
        inclusive = (sum(briers) + 1.0 * n_unmodeled) / (n_scored + n_unmodeled)
        print(f"Inclusive Brier (unmodeled charged as p=0): {inclusive:.3f}")
    if hits + n_unmodeled:
        print(f"Coverage: {hits}/{hits + n_unmodeled} realized pivots were forecast "
              f"({hits / (hits + n_unmodeled):.0%})")

    print("\nCalibration by stated-probability decade:")
    print(f"  {'decade':>8} {'n':>4} {'stated':>7} {'empirical':>10} {'posterior':>10}")
    by_decade = defaultdict(list)
    for row in scored:
        by_decade[decade_of(float(row["p"]))].append(row)
    for decade in sorted(by_decade, key=lambda d: int(d.split("-")[0])):
        bucket = by_decade[decade]
        bucket_hits = sum(int(r["outcome"]) for r in bucket)
        stated = sum(float(r["p"]) for r in bucket) / len(bucket)
        print(f"  {decade:>8} {len(bucket):>4} {stated:>7.0%} "
              f"{bucket_hits / len(bucket):>10.0%} {jeffreys_mean(bucket_hits, len(bucket)):>10.0%}")

    print("\nPer-category (posterior = your prior anchor for the next forecast):")
    print(f"  {'category':>16} {'n':>4} {'hit rate':>9} {'posterior':>10} {'brier':>7} {'unmodeled':>10}")
    categories = sorted({r["category"] for r in scored} | {r["category"] for r in unmodeled})
    for category in categories:
        cat_scored = [r for r in scored if r["category"] == category]
        cat_hits = sum(int(r["outcome"]) for r in cat_scored)
        cat_unmodeled = sum(1 for r in unmodeled if r["category"] == category)
        cat_briers = [(float(r["p"]) - int(r["outcome"])) ** 2 for r in cat_scored]
        rate = f"{cat_hits / len(cat_scored):.0%}" if cat_scored else "-"
        brier = f"{sum(cat_briers) / len(cat_briers):.3f}" if cat_briers else "-"
        print(f"  {category:>16} {len(cat_scored):>4} {rate:>9} "
              f"{jeffreys_mean(cat_hits, len(cat_scored)):>10.0%} {brier:>7} {cat_unmodeled:>10}")

    if unmodeled:
        print("\nUnmodeled pivots by why-missed (overlooked/misweighted are reducible):")
        counts = defaultdict(int)
        for row in unmodeled:
            counts[row.get("why_missed") or "unrecorded"] += 1
        for reason in sorted(counts, key=lambda r: counts[r], reverse=True):
            print(f"  {reason:>12}: {counts[reason]}")


def main() -> int:
    path = ledger_path()
    rows = load_rows(path)
    if not rows:
        print(f"No ledger yet at {path} — anchor on judgment and start accumulating.")
        return 0
    print(f"Ledger: {path}\n")
    report(rows)
    horizons = load_rows(path.with_name("horizons.csv"))
    if horizons:
        horizon_report(rows, horizons)
    return 0


if __name__ == "__main__":
    sys.exit(main())
