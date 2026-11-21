#!/usr/bin/env python3
"""Smoke and unit tests for the Neon Multi-Branch Stage Orchestrator transform
hook (`gemini/scripts/neon_stage_transform.py`) and Claude-parity output
translator (`gemini/skills/neon-stage-pipeline/scripts/stage_translate.py`).
"""

from __future__ import annotations

import ast
import csv
import importlib.util
import json
from pathlib import Path
import py_compile
import subprocess
import sys
import tempfile
import unittest

DOT_WT = Path(__file__).resolve().parents[2]
HOOKS_JSON = DOT_WT / "gemini" / "hooks.json"
TRANSFORM_PY = DOT_WT / "gemini" / "scripts" / "neon_stage_transform.py"
TRANSLATE_PY = DOT_WT / "gemini" / "skills" / "neon-stage-pipeline" / "scripts" / "stage_translate.py"
TEMPLATE_PY = DOT_WT / "gemini" / "skills" / "neon-stage-pipeline" / "references" / "workflow_template.py"


def _load_module(name: str, path: Path):
    spec = importlib.util.spec_from_file_location(name, path)
    assert spec is not None and spec.loader is not None
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


transform_mod = _load_module("neon_stage_transform", TRANSFORM_PY)
translate_mod = _load_module("stage_translate", TRANSLATE_PY)


def _git(repo: Path, *args: str) -> str:
    res = subprocess.run(
        ["git", "-C", str(repo), "-c", "commit.gpgsign=false", *args],
        capture_output=True,
        text=True,
        check=True,
    )
    return res.stdout.strip()


def _init_git_repo(repo: Path) -> str:
    _git(repo, "init", "-q", "-b", "main")
    _git(repo, "config", "user.name", "Test")
    _git(repo, "config", "user.email", "test@example.com")
    (repo / "README.md").write_text("# Test Repo\n", encoding="utf-8")
    (repo / "test").mkdir()
    (repo / "test" / "test_existing.py").write_text("def test_ok():\n    assert True\n", encoding="utf-8")
    (repo / "docs" / "stages" / "forecasts").mkdir(parents=True)
    (repo / "docs" / "stages" / "stage-01-PROMPT.md").write_text(
        "# Stage 01\n\n## Allowed files\n\n- `foo.py`\n- `test/test_new.py`\n- `docs/stages/stage-01-REPORT.md`\n",
        encoding="utf-8",
    )
    _git(repo, "add", "-A")
    _git(repo, "commit", "-q", "-m", "base commit")
    return _git(repo, "rev-parse", "HEAD")


class TestNeonTransformHook(unittest.TestCase):
    def test_pre_invocation_triggers_and_skips_cleanly(self):
        hit = transform_mod.handle_pre_invocation(
            {"lastUserInput": "Please run this with multibranch staging across stages 39-42"}
        )
        self.assertIn("injectSteps", hit)
        msg = hit["injectSteps"][0]["systemMessage"]["systemMessage"]
        self.assertIn("NEON STAGE ORCHESTRATOR TRANSFORM", msg)
        self.assertIn("neon-stage-pipeline/SKILL.md", msg)

        miss = transform_mod.handle_pre_invocation(
            {"lastUserInput": "Check git status in this repository"}
        )
        self.assertEqual(miss, {})

        # CLI invocation survives empty/invalid stdin
        proc = subprocess.run(
            [sys.executable, str(TRANSFORM_PY), "--event", "PreInvocation"],
            input="not-json",
            capture_output=True,
            text=True,
            check=True,
        )
        self.assertEqual(json.loads(proc.stdout), {})

    def test_pre_tool_use_run_workflow_guards_self_and_inherit(self):
        bad_script = """from __future__ import annotations
x = await agent("do work", schema={"type": "string"})
y = await agent("more", schema={"type": "string"}, type_name="self", model="pro")
z = await agent("more2", schema={"type": "string"}, type_name="custom-exec", model="inherit")
"""
        res_bad = transform_mod.handle_pre_tool_use(
            {
                "modelName": "gemini-pro-orchestrator-neon",
                "toolCall": {"name": "run_workflow", "args": {"Script": bad_script}},
            }
        )
        self.assertEqual(res_bad["decision"], "deny")
        self.assertIn("line 2", res_bad["reason"])
        self.assertIn("line 3", res_bad["reason"])
        self.assertIn("line 4", res_bad["reason"])

        good_script = """
res = await agent(
    "do work",
    schema={"type": "string"},
    type_name="stage-executor",
    model="pro",
)
"""
        res_good = transform_mod.handle_pre_tool_use(
            {
                "modelName": "gemini-pro-orchestrator-neon",
                "toolCall": {"name": "run_workflow", "args": {"Script": good_script}},
            }
        )
        self.assertEqual(res_good["decision"], "allow")

        # ScriptPath file check
        with tempfile.TemporaryDirectory() as td:
            sp = Path(td) / "wf.py"
            sp.write_text('res = await agent("hi", schema={"type": "string"})\n', encoding="utf-8")
            res_path = transform_mod.handle_pre_tool_use(
                {
                    "modelName": "Orchestrator (Neon)",
                    "toolCall": {"name": "run_workflow", "args": {"ScriptPath": str(sp)}},
                }
            )
            self.assertEqual(res_path["decision"], "deny")

    def test_pre_tool_use_invoke_subagent_and_non_orchestrator(self):
        deny_sub = transform_mod.handle_pre_tool_use(
            {
                "modelName": "gemini-pro-orchestrator-neon",
                "toolCall": {
                    "name": "invoke_subagent",
                    "args": {"TypeName": "self", "Model": "inherit"},
                },
            }
        )
        self.assertEqual(deny_sub["decision"], "deny")

        allow_custom = transform_mod.handle_pre_tool_use(
            {
                "modelName": "gemini-pro-orchestrator-neon",
                "toolCall": {
                    "name": "invoke_subagent",
                    "args": {"TypeName": "stage-executor", "Model": "pro"},
                },
            }
        )
        self.assertEqual(allow_custom["decision"], "allow")

        allow_non_orch = transform_mod.handle_pre_tool_use(
            {
                "modelName": "gemini-3.8-flash-medium",
                "toolCall": {
                    "name": "invoke_subagent",
                    "args": {"TypeName": "self", "Model": "inherit"},
                },
            }
        )
        self.assertEqual(allow_non_orch["decision"], "allow")


class TestStageTranslateParity(unittest.TestCase):
    def test_verify_reviewer_readonly_and_audit_report(self):
        with tempfile.TemporaryDirectory() as td:
            repo = Path(td)
            base_sha = _init_git_repo(repo)
            _git(repo, "checkout", "-q", "-b", "stage-01-demo")

            (repo / "foo.py").write_text("VALUE = 42\n", encoding="utf-8")
            (repo / "test" / "test_new.py").write_text("def test_new():\n    assert 42 == 42\n", encoding="utf-8")
            (repo / "docs" / "stages" / "stage-01-REPORT.md").write_text(
                "# Stage 01 Report\n\n"
                "## Result\nDone.\n\n"
                "## Executor\nstage-01-demo\n\n"
                "## Gates\nAll pass.\n\n"
                "## Requirement-to-test evidence\n`test_new`\n\n"
                "## Deviations\nNone.\n\n"
                "## Open questions\nNone.\n",
                encoding="utf-8",
            )
            _git(repo, "add", "-A")
            msg = "feat: implement stage 01 demo"
            _git(repo, "commit", "-q", "-m", msg)
            head_sha = _git(repo, "rev-parse", "HEAD")

            ro_ok = translate_mod.verify_reviewer_readonly(repo, head_sha)
            self.assertTrue(ro_ok["ok"])

            audit_ok = translate_mod.audit_report(
                repo,
                base_sha,
                "stage-01-demo",
                "docs/stages/stage-01-REPORT.md",
                msg,
                repo / "docs" / "stages" / "stage-01-PROMPT.md",
            )
            self.assertTrue(audit_ok["ok"], audit_ok["violations"])

            # Reviewer dirties tree -> fails readonly check
            (repo / "scratch.txt").write_text("oops\n", encoding="utf-8")
            ro_dirty = translate_mod.verify_reviewer_readonly(repo, head_sha)
            self.assertFalse(ro_dirty["ok"])
            (repo / "scratch.txt").unlink()

            # Pre-existing test modified -> fails audit_report
            (repo / "test" / "test_existing.py").write_text("def test_ok():\n    assert 1 == 1\n", encoding="utf-8")
            _git(repo, "add", "test/test_existing.py")
            _git(repo, "commit", "-q", "-m", "second commit")
            audit_bad = translate_mod.audit_report(
                repo,
                base_sha,
                "stage-01-demo",
                "docs/stages/stage-01-REPORT.md",
                msg,
                repo / "docs" / "stages" / "stage-01-PROMPT.md",
            )
            self.assertFalse(audit_bad["ok"])
            joined = "\n".join(audit_bad["violations"])
            self.assertIn("Expected exactly 1 commit", joined)
            self.assertIn("Pre-existing test file modified: test/test_existing.py", joined)

    def test_resolve_forecast_brier_md050_and_ledger(self):
        with tempfile.TemporaryDirectory() as td:
            td_path = Path(td)
            fc = td_path / "stage-39-FORECAST.md"
            fc.write_text(
                "horizon: Stage 39 test\n\n"
                "## fc-39-a\n"
                "- category: spec-gap\n"
                '- observation: "Bare components/envelope/inbox/__init__.py and `__init__.py`."\n'
                "- p: 0.30\n"
                "- resolves: at review\n"
                "- if-true: hit\n"
                "- if-false: miss\n\n"
                "## fc-39-b\n"
                "- category: hidden-coupling\n"
                '- observation: "Another __dunder__ path."\n'
                "- p: 0.20\n"
                "- resolves: at review\n"
                "- if-true: hit\n"
                "- if-false: miss\n",
                encoding="utf-8",
            )
            outcomes = {
                "fc-39-a": {"outcome": 1, "evidence": "Caught in Open questions."},
                "fc-39-b": {"outcome": 0, "evidence": "No coupling issue."},
            }
            out_md = td_path / "stage-39-FORECAST-RESOLVED.md"
            ledger = td_path / "ledger.csv"

            res = translate_mod.resolve_forecast(
                fc,
                json.dumps(outcomes),
                out_md,
                ledger_path=ledger,
                repo_name="envelope",
                stage_num=39,
            )
            # ((0.30 - 1)^2 + (0.20 - 0)^2) / 2 = (0.49 + 0.04) / 2 = 0.265
            self.assertAlmostEqual(res["brier_score"], 0.265, places=6)
            self.assertEqual(res["hits"], 1)
            self.assertEqual(res["total"], 2)

            rendered = out_md.read_text(encoding="utf-8")
            self.assertIn("`components/envelope/inbox/__init__.py`", rendered)
            self.assertIn("`__dunder__`", rendered)
            self.assertNotIn("``__init__.py``", rendered)
            self.assertIn("Mean stage Brier score: **0.265000**", rendered)

            with ledger.open(encoding="utf-8") as fh:
                rows = list(csv.reader(fh))
            self.assertEqual(len(rows), 3)
            self.assertEqual(rows[0][0], "timestamp")
            self.assertEqual(rows[1][3], "fc-39-a")
            self.assertEqual(rows[2][6], "0")

    def test_check_retro_and_render_handoff(self):
        self.assertTrue(translate_mod.check_retro(40)["retro_required"])
        self.assertFalse(translate_mod.check_retro(39)["retro_required"])

        with tempfile.TemporaryDirectory() as td:
            repo = Path(td)
            _init_git_repo(repo)
            _git(repo, "checkout", "-q", "-b", "feat-branch")
            (repo / "a.txt").write_text("x\n", encoding="utf-8")
            _git(repo, "add", "a.txt")
            _git(repo, "commit", "-q", "-m", "feat: stage 39")

            summary = repo / "summary.json"
            summary.write_text(
                json.dumps(
                    {
                        "stages": [
                            {
                                "stage": 39,
                                "commit": "abc1234",
                                "verdict": "MECHANICALLY CLEAN",
                                "baseline_tests": 511,
                                "final_tests": 518,
                                "brier": 0.191667,
                                "hits": "1/3",
                                "deviations": [],
                                "open_questions": ["Follow up ACK direction"],
                                "friction_ids": ["fr-001"],
                            }
                        ]
                    }
                ),
                encoding="utf-8",
            )
            handoff = translate_mod.render_handoff(summary, repo, "main")
            self.assertIn("# Coordinator Handoff — `feat-branch`", handoff)
            self.assertIn("511 -> 518", handoff)
            self.assertIn("Follow up ACK direction", handoff)
            self.assertIn("`fr-001`", handoff)
            self.assertIn("worktree-ship", handoff)

    def test_config_syntax_and_hooks_json(self):
        hooks = json.loads(HOOKS_JSON.read_text(encoding="utf-8"))
        self.assertIn("away-recap", hooks)
        self.assertIn("neon-stage-orchestrator", hooks)
        self.assertIn("PreInvocation", hooks["neon-stage-orchestrator"])
        self.assertIn("PreToolUse", hooks["neon-stage-orchestrator"])

        py_compile.compile(str(TRANSFORM_PY), doraise=True)
        py_compile.compile(str(TRANSLATE_PY), doraise=True)

        # Validate workflow_template.py using the same top-level-await wrapper
        template_src = TEMPLATE_PY.read_text(encoding="utf-8")
        issues = transform_mod.find_unsafe_workflow_agent_calls(template_src)
        self.assertEqual(issues, [], f"Template must pass PreToolUse guard cleanly: {issues}")
        tree, _ = transform_mod._parse_workflow_ast(template_src)
        self.assertIsInstance(tree, ast.Module)


if __name__ == "__main__":
    unittest.main()
