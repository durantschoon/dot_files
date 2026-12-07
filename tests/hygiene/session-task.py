#!/usr/bin/env python3
"""Checks that `tmux-hygiene` finds a session's task when the task has hyphens.

A job is named `<repo>-<task>`, and a task may be `TBD-sonnet`.  The notes
file is `logs/<task>.notes.md`, so reading the task as "the text after the
last hyphen" looked for `logs/sonnet.notes.md`.  Scratch directories only;
no tmux server is needed, the session's `JOB_TASK` is passed in.

Run: python3 tests/hygiene/session-task.py
"""

from __future__ import annotations

import importlib.util
from importlib.machinery import SourceFileLoader
from pathlib import Path
import shutil
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_loader(
    "tmux_hygiene", SourceFileLoader("tmux_hygiene", str(ROOT / "bin" / "tmux-hygiene")))
hygiene = importlib.util.module_from_spec(spec)
spec.loader.exec_module(hygiene)


class TaskFromNameTests(unittest.TestCase):
    def test_task_with_hyphens_keeps_every_segment(self):
        self.assertEqual(
            hygiene.task_from_name("central-command-TBD-sonnet", "central-command"), "TBD-sonnet")

    def test_session_named_for_the_repo_is_main(self):
        self.assertEqual(hygiene.task_from_name("central-command", "central-command"), "main")

    def test_single_word_task(self):
        self.assertEqual(hygiene.task_from_name("dot-files-7b", "dot-files"), "7b")

    def test_name_outside_the_repo_falls_back_to_last_segment(self):
        self.assertEqual(hygiene.task_from_name("scratch-notes", "central-command"), "notes")

    def test_job_task_wins_over_the_name(self):
        self.assertEqual(
            hygiene.session_task("central-command-old", "/nonexistent/central-command", "renamed"),
            "renamed")


class FindHeadlineTests(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp()).resolve()
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.repo = self.tmp / "Central_Command"
        (self.repo / "logs").mkdir(parents=True)

    def note(self, task: str, headline: str) -> Path:
        path = self.repo / "logs" / f"{task}.notes.md"
        path.write_text(f"# {headline}\n", encoding="utf-8")
        return path

    def test_slug_is_lowercased_with_hyphens(self):
        self.assertEqual(hygiene.repo_slug(str(self.repo)), "central-command")

    def test_hyphenated_task_reads_its_own_notes(self):
        self.note("sonnet", "the wrong file, and the newer one")
        own = self.note("TBD-sonnet", "the job's own headline")
        headline, note_file, _ = hygiene.find_headline(
            "central-command-TBD-sonnet", str(self.repo), job_task="")
        self.assertEqual((headline, note_file), ("the job's own headline", str(own)))

    def test_job_task_selects_the_notes_after_a_rename(self):
        self.note("TBD-sonnet", "old word")
        renamed = self.note("icons", "new word")
        headline, note_file, _ = hygiene.find_headline(
            "central-command-TBD-sonnet", str(self.repo), job_task="icons")
        self.assertEqual((headline, note_file), ("new word", str(renamed)))


if __name__ == "__main__":
    unittest.main()
