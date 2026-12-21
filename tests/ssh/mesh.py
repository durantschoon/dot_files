#!/usr/bin/env python3
"""Tests for bin/ssh-mesh with a fake ssh on PATH; no network, HOME is a temp dir."""
import importlib.machinery
import importlib.util
import os
import stat
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
loader = importlib.machinery.SourceFileLoader("ssh_mesh", str(ROOT / "bin" / "ssh-mesh"))
spec = importlib.util.spec_from_loader("ssh_mesh", loader)
mesh = importlib.util.module_from_spec(spec)
loader.exec_module(mesh)

FAKE_SSH = """#!/bin/sh
# The "remote" accepts me with a key and shows one public key; a login back
# from it works only once that key is in $FAKE_AUTH.
echo "$*" >> "$FAKE_LOG"
case "$*" in
  *"ssh -o BatchMode"*) grep -qF "$FAKE_KEY" "$FAKE_AUTH" 2>/dev/null; exit $? ;;
  *"cat ~/.ssh/"*) echo "$FAKE_KEY"; exit 0 ;;
  *down*) echo "ssh: connect to host down port 22: Operation timed out" >&2; exit 255 ;;
  *) exit 0 ;;
esac
"""


class PureTests(unittest.TestCase):
    def test_user_comes_from_argument_then_table_then_default(self):
        tables = {"popowl": {"user": "durants"}, "geeeks": {}}
        self.assertEqual(mesh.split_target("popowl", tables, "durant"), ("popowl", "durants"))
        self.assertEqual(mesh.split_target("geeeks", tables, "durant"), ("geeeks", "durant"))
        self.assertEqual(mesh.split_target("me@popowl", tables, "durant"), ("popowl", "me"))

    def test_pick_key_prefers_user_at_host_then_renamed_account(self):
        keys = "ssh-ed25519 A durant@minius\nssh-ed25519 B durants@popowl\nssh-rsa C durants@popowl\n"
        self.assertTrue(mesh.pick_key(keys, "durants", "popowl").endswith("durants@popowl"))
        self.assertIn(" B ", mesh.pick_key(keys, "durants", "popowl"))
        # account renamed after the key was made: comment still says durant@popowl
        self.assertIn(" D ", mesh.pick_key("ssh-ed25519 D durant@popowl", "durants", "popowl"))
        self.assertIsNone(mesh.pick_key("ssh-rsa C durants@popowl", "durants", "popowl"))

    def test_authorize_here_adds_once_and_keeps_modes(self):
        with tempfile.TemporaryDirectory() as tmp:
            auth = Path(tmp) / ".ssh" / "authorized_keys"
            self.assertTrue(mesh.authorize_here("ssh-ed25519 A x@y", auth))
            self.assertFalse(mesh.authorize_here("ssh-ed25519 A x@y", auth))
            self.assertEqual(auth.read_text(), "ssh-ed25519 A x@y\n")
            self.assertEqual(stat.S_IMODE(auth.stat().st_mode), 0o600)
            self.assertEqual(stat.S_IMODE(auth.parent.stat().st_mode), 0o700)


class RunTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        tmp = Path(self.tmp.name)
        (tmp / "bin").mkdir()
        fake = tmp / "bin" / "ssh"
        fake.write_text(FAKE_SSH)
        fake.chmod(0o755)
        (tmp / "machines.toml").write_text('[machines.box]\n[machines.popowl]\nuser = "durants"\n[machines.down]\n')
        self.env = dict(os.environ, PATH=f"{tmp / 'bin'}:{os.environ['PATH']}", HOME=str(tmp / "home"),
                        FAKE_LOG=str(tmp / "log"), FAKE_KEY="ssh-ed25519 KEYB durant@box",
                        FAKE_AUTH=str(tmp / "home/.ssh/authorized_keys"), MESH_FILE=str(tmp / "machines.toml"),
                        SSH_MESH_SELF="here")
        (tmp / "home/.ssh").mkdir(parents=True)
        self.tmp_path = tmp

    def tearDown(self):
        self.tmp.cleanup()

    def run_mesh(self, *args):
        return subprocess.run([sys.executable, str(ROOT / "bin" / "ssh-mesh"), *args],
                              env=self.env, capture_output=True, text=True)

    def test_dry_run_changes_nothing(self):
        done = self.run_mesh("-n", "box")
        self.assertFalse((self.tmp_path / "home/.ssh/authorized_keys").exists())
        self.assertIn("missing", done.stdout)

    def test_yes_authorizes_the_remote_key_and_reverse_login_works(self):
        done = self.run_mesh("-y", "box")
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)
        self.assertIn("KEYB", (self.tmp_path / "home/.ssh/authorized_keys").read_text())
        # rerun: nothing more to do, still ok
        self.assertEqual(self.run_mesh("-y", "box").returncode, 0)

    def test_machine_table_user_is_used_for_that_machine_only(self):
        self.run_mesh("-n", "box", "popowl")
        log = (self.tmp_path / "log").read_text()
        self.assertIn("durants@popowl", log)
        self.assertIn("durant@box", log)

    def test_unreachable_machine_is_reported_not_fatal(self):
        done = self.run_mesh("-y", "down", "box")
        self.assertIn("unreachable", done.stdout)
        self.assertIn('make setup-ssh-mesh HOSTS="down"', done.stdout)
        self.assertIn("KEYB", (self.tmp_path / "home/.ssh/authorized_keys").read_text())
        self.assertEqual(done.returncode, 1)

    def test_allow_unreachable_exits_zero_and_skips_backup_in_pending(self):
        (self.tmp_path / "machines.toml").write_text(
            '[machines.box]\n[machines.down]\n[machines.downbackup]\nbackup = true\n'
        )
        pending = self.tmp_path / "pending.txt"
        done = self.run_mesh("-y", "--allow-unreachable", "--pending-file", str(pending), "box", "down", "downbackup")
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)
        self.assertEqual(pending.read_text(), "down")
        self.assertIn('make setup-ssh-mesh HOSTS="down"', done.stdout)
        self.assertIn("(backup hosts offline: downbackup)", done.stdout)

    def test_allow_unreachable_still_fails_on_reachable_missing_key(self):
        done = self.run_mesh("-n", "--allow-unreachable", "box", "down")
        self.assertEqual(done.returncode, 1, done.stdout + done.stderr)


if __name__ == "__main__":
    unittest.main()
