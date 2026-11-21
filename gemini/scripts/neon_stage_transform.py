#!/usr/bin/env python3
"""Ingress transform (PreInvocation) and Orchestrator safety guard (PreToolUse)
for multi-branch stage pipeline requests in Antigravity / Gemini CLI.

Stdlib-only so it runs directly inside Guix/system Python without dependencies.
"""

from __future__ import annotations

import argparse
import ast
import json
from pathlib import Path
import re
import sys
from typing import Any

MULTIBRANCH_STAGE_PATTERNS = (
    r"\bmultibranch\s+stag(?:e|ing)\b",
    r"\bmulti-branch(?:ed)?\s+stag(?:e|ing)\b",
    r"\bmulti-stag(?:e|ed)\s+branch(?:es)?\b",
    r"\bbranching[- ]stages\b",
    r"\bstage[- ]pipeline\b",
    r"\brun\s+the\s+(?:stage\s+)?pipeline\b",
    r"\bstaged\s+branch(?:es)?\b",
    r"\bas\s+(?:a\s+)?multi[- ]?stag(?:e|ed)\b",
    r"/stage-pipeline\b",
    r"\bstage(?:s)?\s+\d+\s*[-–]\s*\d+\b",
)

MULTIBRANCH_REGEX = re.compile("|".join(MULTIBRANCH_STAGE_PATTERNS), re.IGNORECASE)

TRANSFORM_DIRECTIVE = (
    "[NEON STAGE ORCHESTRATOR TRANSFORM]\n"
    "A multi-branch staged pipeline request was detected under an Orchestrator model.\n"
    "Follow ~/.gemini/config/skills/neon-stage-pipeline/SKILL.md strictly:\n"
    "1. Planning turn: scout read-only, check `NN % 5 == 0` retro trigger via "
    "`~/.gemini/config/skills/neon-stage-pipeline/scripts/stage_translate.py check-retro --stage <NN>`, "
    "reserve stage numbers avoiding parallel worktrees, size model tiers using N_IAS "
    "(`flash` for Tier-1/forecast resolution, `pro` for complex executors/reviewers), "
    "and hand off the complete multi-stage contract via `exit_plan_mode`.\n"
    "2. Subagent rule: NEVER spawn `type_name=\"self\"` or `model=\"inherit\"` inside "
    "`run_workflow` or `invoke_subagent` (they inherit the dual-model preset without a "
    "planning turn and deadlock on `[plan review due]`). Always define dedicated custom "
    "subagents (`stage-executor`, `stage-reviewer`, `stage-forecast-resolver`) via "
    "`define_subagent` and pass explicit `type_name=...` and `model=\"pro\"|\"flash\"`.\n"
    "3. Worktrees & git: create linked git worktrees under `<repo>/.claude/worktrees/stage-<NN>-<slug>` "
    "with `workspace=\"inherit\"`, merge with `--ff-only` into the feature integration worktree, "
    "and delete merged stage branches from the integration worktree (`git -C <integration_wt> branch -d`).\n"
    "4. Claude-parity egress translation: after each stage and at hand-back, run "
    "`~/.gemini/config/skills/neon-stage-pipeline/scripts/stage_translate.py` "
    "(`verify-reviewer-readonly`, `audit-report`, `resolve-forecast`, `render-handoff`)."
)


def is_orchestrator_model(model_name: str | None) -> bool:
    """Return True when the active model is an Orchestrator / dual-phase preset."""
    if not model_name:
        return True
    lowered = model_name.strip().lower()
    if lowered in ("", "auto"):
        return True
    return any(tok in lowered for tok in ("orchestrator", "neon", "argon"))


def matches_multibranch_stage_request(text: str | None) -> bool:
    """Return True if the user message requests multi-branch / staged work."""
    if not text:
        return False
    return bool(MULTIBRANCH_REGEX.search(text))


def _parse_workflow_ast(source: str) -> tuple[ast.Module, int]:
    """Parse a run_workflow Python script, supporting top-level await.

    Returns (ast_module, line_offset) where source line = node.lineno - line_offset.
    """
    lines = source.splitlines()
    cleaned = [
        ("# " + ln if re.match(r"^\s*from\s+__future__\s+import\b", ln) else ln)
        for ln in lines
    ]
    body = "\n".join("    " + ln for ln in cleaned) if cleaned else "    pass"
    wrapped = f"async def _wf():\n{body}\n"
    try:
        return ast.parse(wrapped), 1
    except SyntaxError:
        return ast.parse(source), 0


def _const_str_or_none(node: ast.AST) -> tuple[bool, Any]:
    """If node is a constant string or None, return (True, value); else (False, None)."""
    if isinstance(node, ast.Constant) and (isinstance(node.value, str) or node.value is None):
        return True, node.value
    return False, None


def find_unsafe_workflow_agent_calls(source: str) -> list[str]:
    """Inspect run_workflow Python source for unsafe agent() calls under Orchestrator.

    Flags any `agent(...)` call where:
    - `type_name` keyword is omitted or literal `"self"` / `None`
    - `model` keyword is omitted or literal `"inherit"` / `None`
    """
    tree, offset = _parse_workflow_ast(source)
    issues: list[str] = []

    for node in ast.walk(tree):
        if not isinstance(node, ast.Call):
            continue
        is_agent_call = (
            (isinstance(node.func, ast.Name) and node.func.id == "agent")
            or (isinstance(node.func, ast.Attribute) and node.func.attr == "agent")
        )
        if not is_agent_call:
            continue

        line_no = max(1, getattr(node, "lineno", 1) - offset)
        kw_map = {kw.arg: kw.value for kw in node.keywords if kw.arg is not None}

        if "type_name" not in kw_map:
            issues.append(f"line {line_no}: `agent(...)` omits `type_name` (defaults to 'self')")
        else:
            is_const, val = _const_str_or_none(kw_map["type_name"])
            if is_const and val in ("self", None, ""):
                issues.append(f"line {line_no}: `agent(...)` sets `type_name={val!r}`")

        if "model" not in kw_map:
            issues.append(f"line {line_no}: `agent(...)` omits `model` (defaults to 'inherit')")
        else:
            is_const, val = _const_str_or_none(kw_map["model"])
            if is_const and val in ("inherit", None, ""):
                issues.append(f"line {line_no}: `agent(...)` sets `model={val!r}`")

    return issues


def handle_pre_invocation(payload: dict[str, Any]) -> dict[str, Any]:
    """Handle PreInvocation hook: inject Neon stage pipeline directive when matched."""
    last_input = payload.get("lastUserInput", "")
    if not isinstance(last_input, str) or not matches_multibranch_stage_request(last_input):
        return {}
    return {
        "injectSteps": [
            {
                "systemMessage": {
                    "systemMessage": TRANSFORM_DIRECTIVE,
                }
            }
        ]
    }


def handle_pre_tool_use(payload: dict[str, Any]) -> dict[str, Any]:
    """Handle PreToolUse hook: block deadlocking self/inherit spawns under Orchestrator."""
    model_name = payload.get("modelName", "")
    if not is_orchestrator_model(model_name if isinstance(model_name, str) else ""):
        return {"decision": "allow"}

    tool_call = payload.get("toolCall") or {}
    if not isinstance(tool_call, dict):
        return {"decision": "allow"}

    tool_name = tool_call.get("name", "")
    args = tool_call.get("args") or {}
    if not isinstance(args, dict):
        return {"decision": "allow"}

    if tool_name == "invoke_subagent":
        type_name = args.get("TypeName", "self")
        model = args.get("Model", "inherit")
        if type_name in ("self", None, "") and model in ("inherit", None, ""):
            return {
                "decision": "deny",
                "reason": (
                    "Blocked invoke_subagent(TypeName='self', Model='inherit') under an Orchestrator "
                    "model: the child inherits plan-execute hooks without a planning turn and deadlocks on "
                    "`[plan review due]`. Define a custom subagent via `define_subagent` or set an explicit "
                    "non-inherit `Model` ('pro' or 'flash')."
                ),
            }
        return {"decision": "allow"}

    if tool_name == "run_workflow":
        source = args.get("Script")
        if not isinstance(source, str) or not source.strip():
            script_path = args.get("ScriptPath")
            if isinstance(script_path, str) and script_path.strip():
                try:
                    source = Path(script_path).read_text(encoding="utf-8")
                except OSError:
                    return {"decision": "allow"}
            else:
                return {"decision": "allow"}

        try:
            issues = find_unsafe_workflow_agent_calls(source)
        except SyntaxError:
            return {"decision": "allow"}

        if issues:
            joined = "; ".join(issues)
            return {
                "decision": "deny",
                "reason": (
                    "Blocked `run_workflow` under Orchestrator model due to unsafe `agent(...)` calls "
                    f"({joined}). Under Orchestrator presets, `type_name='self'` / `model='inherit'` "
                    "deadlocks subagents on `[plan review due]`. Define custom subagents via "
                    "`define_subagent` (`stage-executor`, `stage-reviewer`, `stage-forecast-resolver`) "
                    "and pass explicit `type_name=...` and `model='pro'|'flash'`."
                ),
            }

    return {"decision": "allow"}


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Neon Stage Orchestrator Antigravity hook")
    parser.add_argument(
        "--event",
        choices=["PreInvocation", "PreToolUse"],
        default=None,
        help="Hook event name (falls back to hookEventName in stdin JSON)",
    )
    args = parser.parse_args(argv)

    payload: dict[str, Any] = {}
    try:
        if not sys.stdin.isatty():
            raw = sys.stdin.read()
            if raw.strip():
                loaded = json.loads(raw)
                if isinstance(loaded, dict):
                    payload = loaded
    except Exception:
        payload = {}

    event = args.event or payload.get("hookEventName")
    if event == "PreToolUse":
        out = handle_pre_tool_use(payload)
    else:
        out = handle_pre_invocation(payload)

    print(json.dumps(out))
    return 0


if __name__ == "__main__":
    sys.exit(main())
