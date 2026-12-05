#!/usr/bin/env python3
"""Hermetic checks for the envelope-checkouts-missing-from-mr report.  Scratch repos only."""

from __future__ import annotations

import importlib.util
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("worktree_hygiene", ROOT / "bin" / "worktree_hygiene.py")
hygiene = importlib.util.module_from_spec(spec)
spec.loader.exec_module(hygiene)


def git(cwd, *args):
    subprocess.run(["git", "-C", str(cwd), "-c", "user.name=Test", "-c", "user.email=t@example.com",
                    "-c", "commit.gpgsign=false", *args], check=True, capture_output=True, text=True)


class Unlisted(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.main = self.root / "ENVELOPE_MAIN"
        self.main.mkdir()
        git(self.main, "init", "-q", "-b", "main")
        git(self.main, "commit", "-q", "--allow-empty", "-m", "initial")
        for name in ("listed", "forgotten"):
            git(self.main, "worktree", "add", "-q", "-b", name, str(self.root / f"e{name}"))
        (self.root / "eplain-folder").mkdir()

    def scan(self, *names):
        listed = [str(self.main), *(str(self.root / n) for n in names)]
        return hygiene.unlisted_envelope_checkouts(listed, self.root)

    def test_reports_only_the_unlisted_checkout(self):
        found = self.scan("elisted")
        self.assertEqual([(f["name"], f["branch"], f["linked"]) for f in found],
                         [("eforgotten", "forgotten", True)])
        self.assertIn("[Repos/enveloped/eforgotten]\n"
                      'checkout = git -C "$MR_REPO/../ENVELOPE_MAIN" worktree add "$MR_REPO" \'forgotten\'\n```',
                      hygiene.unlisted_markdown(found))
        self.assertIn("eforgotten", hygiene.unlisted_item(found))

    def test_silent_when_all_listed(self):
        found = self.scan("elisted", "eforgotten")
        self.assertEqual(found, [])
        self.assertEqual(hygiene.unlisted_markdown(found), "")
        self.assertIsNone(hygiene.unlisted_item(found))

    def test_detached_head_gets_no_checkout_line(self):
        git(self.root / "eforgotten", "checkout", "-q", "--detach")
        text = hygiene.unlisted_markdown(self.scan("elisted"))
        self.assertIn("detached HEAD", text)
        self.assertNotIn("worktree add", text)


if __name__ == "__main__":
    unittest.main()
