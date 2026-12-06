#!/usr/bin/env python3
"""Run the `pushahead` action of .mrconfig against throwaway git repos.

The action and its `lib` are read from .mrconfig with mr's own rule for
continued values, and composed into the shell mr would run, so no `mr`
binary and no network are needed.  Each test builds a bare "remote", a
working clone and, when the remote has to move, a second clone.

  python3 tests/mr/pushahead.py
  MRCONFIG_UNDER_TEST=/path/to/old/.mrconfig python3 tests/mr/pushahead.py
      runs the same cases against another copy, to see them fail there.
"""
import os
from pathlib import Path
import re
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
MRCONFIG = Path(os.environ.get("MRCONFIG_UNDER_TEST", ROOT / ".mrconfig"))


def config_value(name):
    """The value of `name =` in .mrconfig, continuation lines joined as mr joins them."""
    lines = MRCONFIG.read_text().split("\n")
    start = lines.index(name + " =")
    continued = []
    for line in lines[start + 1:]:
        match = re.match(r"^\s(.+)", line)
        if not match:
            break
        continued.append(match.group(1))
    return "\n".join(continued)


# mr: "set -e;" . lib . "my_sh(){ command\n }; my_sh params"
ACTION = "set -e;" + config_value("lib") + "\nmy_sh(){ " + config_value("pushahead") + '\n }; my_sh "$@"'


class PushAhead(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.top = Path(temporary.name).resolve()
        gitconfig = self.top / "gitconfig"
        gitconfig.write_text(
            "[user]\n\tname = Test\n\temail = test@example.invalid\n"
            "[init]\n\tdefaultBranch = main\n"
            "[commit]\n\tgpgsign = false\n"
            "[pull]\n\trebase = true\n"
            "[protocol \"file\"]\n\tallow = always\n"
            "[advice]\n\tmergeConflict = false\n")
        self.env = dict(os.environ, HOME=str(self.top), GIT_CONFIG_GLOBAL=str(gitconfig),
                        GIT_CONFIG_NOSYSTEM="1", XDG_STATE_HOME=str(self.top / "state"),
                        GIT_TERMINAL_PROMPT="0")
        self.remote = self.top / "remote.git"
        self.git(self.top, "init", "-q", "--bare", str(self.remote))
        self.work = self.clone("work")
        self.commit(self.work, "f", "base\n", "base")
        self.commit(self.work, "g", "base\n", "add g")
        self.git(self.work, "push", "-q", "-u", "origin", "main")

    # ------------------------------------------------------------- helpers

    def git(self, repo, *args, check=True):
        result = subprocess.run(["git", "-C", str(repo), *args], env=self.env,
                                capture_output=True, text=True)
        if check and result.returncode != 0:
            self.fail("git %s failed in %s:\n%s%s" % (" ".join(args), repo, result.stdout, result.stderr))
        return result.stdout.strip()

    def clone(self, name):
        path = self.top / name
        self.git(self.top, "clone", "-q", str(self.remote), str(path))
        self.git(path, "checkout", "-q", "-B", "main")
        return path

    def commit(self, repo, name, content, message):
        (repo / name).write_text(content)
        self.git(repo, "add", "--", name)
        self.git(repo, "commit", "-q", "-m", message)
        return self.git(repo, "rev-parse", "HEAD")

    def remote_moves(self, name, content, message="remote change"):
        """Someone else pushes a commit to the remote's main."""
        other = self.top / "other"
        if not other.exists():
            self.clone("other")
            self.git(other, "branch", "-q", "--set-upstream-to=origin/main")
        self.git(other, "pull", "-q", "--rebase")
        sha = self.commit(other, name, content, message)
        self.git(other, "push", "-q", "origin", "main")
        return sha

    def local_merge(self, conflicting=True):
        """Leave an unpushed merge at the tip of work's main, as the envelope's
        "Merge main into <branch> (preserving branch state)" does."""
        self.git(self.work, "checkout", "-q", "-b", "side")
        self.commit(self.work, "f" if conflicting else "side.txt", "side\n", "side change 1")
        self.commit(self.work, "side2.txt", "side\n", "side change 2")
        self.git(self.work, "checkout", "-q", "main")
        self.commit(self.work, "f", "ours\n", "our change")
        self.git(self.work, "merge", "-q", "--no-ff", "-X", "ours", "-m", "Merge side (preserving branch state)", "side")
        return self.git(self.work, "rev-parse", "HEAD")

    def pushahead(self, *args, repo=None):
        repo = repo or self.work
        return subprocess.run(["sh", "-c", ACTION, "sh", *args], cwd=repo,
                              env=dict(self.env, MR_REPO=str(repo)), capture_output=True, text=True)

    def remote_tip(self, remote=None):
        return self.git(remote or self.remote, "rev-parse", "refs/heads/main")

    def tip(self, repo=None):
        return self.git(repo or self.work, "rev-parse", "HEAD")

    def parents(self, repo, rev="HEAD"):
        return len(self.git(repo, "rev-list", "--parents", "-n", "1", rev).split()) - 1

    def in_progress(self, repo=None):
        git_dir = Path(self.git(repo or self.work, "rev-parse", "--absolute-git-dir"))
        return [name for name in ("rebase-merge", "rebase-apply", "MERGE_HEAD", "CHERRY_PICK_HEAD")
                if (git_dir / name).exists()]

    def failures(self):
        """Rows of the failure log as (repo, branch, step)."""
        log = self.top / "state" / "mr-push-ahead" / "failures.tsv"
        if not log.exists():
            return []
        return [tuple(line.split("\t")[1:4]) for line in log.read_text().splitlines()]

    def assert_untouched(self, tip_before, dirty_file=None):
        self.assertEqual(self.tip(), tip_before)
        self.assertEqual(self.git(self.work, "symbolic-ref", "--short", "HEAD"), "main")
        self.assertEqual(self.in_progress(), [])
        if dirty_file:
            self.assertEqual((self.work / dirty_file).read_text(), "uncommitted\n")
            self.assertEqual(self.git(self.work, "stash", "list"), "")

    # --------------------------------------------- nothing new on the remote

    def test_unpushed_merge_is_pushed_as_a_merge(self):
        """The 2026-12-05 failure: a merge at the tip, nothing new upstream."""
        merge = self.local_merge(conflicting=True)
        result = self.pushahead()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.in_progress(), [])
        self.assertEqual(self.tip(), merge)
        self.assertEqual(self.remote_tip(), merge)
        self.assertEqual(self.parents(self.remote), 2)
        self.assertEqual(self.failures(), [])

    def test_not_ahead_is_silent(self):
        result = self.pushahead()
        self.assertEqual((result.returncode, result.stdout, result.stderr), (0, "", ""))

    def test_dry_run_changes_nothing(self):
        before = self.remote_tip()
        local = self.commit(self.work, "h", "local\n", "local adds h")
        result = self.pushahead("--dry-run")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((self.tip(), self.remote_tip()), (local, before))

    def test_dry_run_says_what_a_moved_remote_would_need(self):
        local = self.commit(self.work, "h", "local\n", "local adds h")
        moved = self.remote_moves("other.txt", "remote\n")
        result = self.pushahead("--dry-run")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("would rebase, then push 1 commit(s)", result.stdout)
        self.assertEqual((self.tip(), self.remote_tip()), (local, moved))

    # ------------------------------------------------------ the remote moved

    def test_linear_commits_are_rebased_onto_a_moved_remote(self):
        self.commit(self.work, "h", "local\n", "local adds h")
        theirs = self.remote_moves("other.txt", "remote\n")
        result = self.pushahead()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.remote_tip(), self.tip())
        self.assertEqual(self.parents(self.work), 1)
        self.assertEqual(self.git(self.work, "rev-parse", "HEAD~1"), theirs)

    def test_rebase_conflict_is_undone_and_recorded(self):
        local = self.commit(self.work, "f", "local\n", "local edits f")
        (self.work / "g").write_text("uncommitted\n")
        theirs = self.remote_moves("f", "remote\n")
        result = self.pushahead()
        self.assertNotEqual(result.returncode, 0)
        self.assert_untouched(local, dirty_file="g")
        self.assertEqual(self.remote_tip(), theirs)
        self.assertEqual(self.failures(), [(str(self.work), "main", "rebase")])
        self.assertIn("the branch is as it was", result.stderr)

    def test_merge_in_range_is_merged_not_flattened(self):
        merge = self.local_merge(conflicting=True)
        theirs = self.remote_moves("other.txt", "remote\n")
        result = self.pushahead()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.remote_tip(), self.tip())
        self.assertEqual(self.parents(self.work), 2)
        for kept in (merge, theirs):
            self.git(self.work, "merge-base", "--is-ancestor", kept, "HEAD")

    def test_merge_conflict_is_undone_and_recorded(self):
        merge = self.local_merge(conflicting=True)
        (self.work / "g").write_text("uncommitted\n")
        theirs = self.remote_moves("f", "remote\n")
        result = self.pushahead()
        self.assertNotEqual(result.returncode, 0)
        self.assert_untouched(merge, dirty_file="g")
        self.assertEqual(self.remote_tip(), theirs)
        self.assertEqual(self.failures(), [(str(self.work), "main", "merge")])

    def test_uncommitted_changes_that_do_not_reapply_stop_the_push(self):
        self.commit(self.work, "h", "local\n", "local adds h")
        (self.work / "g").write_text("uncommitted\n")
        theirs = self.remote_moves("g", "remote\n")
        result = self.pushahead()
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.remote_tip(), theirs)
        self.assertEqual(self.failures(), [(str(self.work), "main", "unmerged")])
        self.assertEqual(len(self.git(self.work, "stash", "list").splitlines()), 1)

    # ------------------------------------------------- already stuck, refused

    def test_repo_already_mid_rebase_is_reported_not_skipped(self):
        self.commit(self.work, "f", "local\n", "local edits f")
        self.remote_moves("f", "remote\n")
        self.git(self.work, "fetch", "-q")
        self.git(self.work, "rebase", "origin/main", check=False)
        self.assertEqual(self.in_progress(), ["rebase-merge"])
        result = self.pushahead()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("in the middle of a rebase", result.stderr)
        self.assertEqual(self.in_progress(), ["rebase-merge"], "a rebase it did not start is left alone")
        self.assertEqual([row[2] for row in self.failures()], ["stuck"])

    def test_refused_push_is_recorded(self):
        hook = self.remote / "hooks" / "pre-receive"
        hook.write_text("#!/bin/sh\necho 'policy says no' >&2\nexit 1\n")
        hook.chmod(0o755)
        local = self.commit(self.work, "h", "local\n", "local adds h")
        before = self.remote_tip()
        result = self.pushahead()
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual((self.tip(), self.remote_tip()), (local, before))
        self.assertEqual(self.failures(), [(str(self.work), "main", "push")])

    def test_remote_moving_during_the_push_is_retried_once(self):
        """The first push is refused while someone else's commit lands."""
        other = self.clone("other")
        self.git(other, "branch", "-q", "--set-upstream-to=origin/main")
        theirs = self.commit(other, "other.txt", "remote\n", "lands during our push")
        hook = self.remote / "hooks" / "pre-receive"
        hook.write_text(
            "#!/bin/sh\n"
            "[ -e \"$PWD/raced\" ] && exit 0\n"
            ": > \"$PWD/raced\"\n"
            "unset $(git rev-parse --local-env-vars) GIT_QUARANTINE_PATH\n"
            "git -C '%s' push -q origin main\n"
            "exit 1\n" % other)
        hook.chmod(0o755)
        self.commit(self.work, "h", "local\n", "local adds h")
        result = self.pushahead()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("trying once more", result.stderr)
        self.assertEqual(self.remote_tip(), self.tip())
        self.git(self.work, "merge-base", "--is-ancestor", theirs, "HEAD")
        self.assertEqual(self.failures(), [])

    # ------------------------------------------------------------ submodules

    def superproject(self, name="sub"):
        """Add a submodule `name` to the superproject clone, both pushed.

        Returns (submodule checkout, its bare remote, a second clone of that remote).
        """
        sub_remote = self.top / (name + ".git")
        self.git(self.top, "init", "-q", "--bare", str(sub_remote))
        seed = self.top / (name + "-seed")
        self.git(self.top, "clone", "-q", str(sub_remote), str(seed))
        self.git(seed, "checkout", "-q", "-B", "main")
        self.commit(seed, "s", "base\n", name + " base")
        self.git(seed, "push", "-q", "-u", "origin", "main")
        self.git(self.work, "submodule", "--quiet", "add", str(sub_remote), name)
        self.git(self.work, "commit", "-q", "-m", "add " + name)
        self.git(self.work, "push", "-q")
        return self.work / name, sub_remote, seed

    def test_submodule_ahead_is_pushed(self):
        sub, sub_remote, _seed = self.superproject()
        local = self.commit(sub, "s2", "local\n", "sub local")
        result = self.pushahead()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.remote_tip(sub_remote), local)

    def test_failing_submodule_stops_the_superproject_push(self):
        sub, sub_remote, seed = self.superproject()
        local_sub = self.commit(sub, "s", "local\n", "sub local edits s")
        theirs = self.commit(seed, "s", "remote\n", "sub remote edits s")
        self.git(seed, "push", "-q")
        self.git(self.work, "add", "sub")
        self.git(self.work, "commit", "-q", "-m", "bump sub")
        super_before = self.remote_tip()
        result = self.pushahead()
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual((self.tip(sub), self.in_progress(sub)), (local_sub, []))
        self.assertEqual(self.remote_tip(sub_remote), theirs)
        self.assertEqual(self.remote_tip(), super_before, "the superproject must not be pushed past a failed submodule")
        self.assertEqual(self.failures(), [(str(self.work) + "/sub", "main", "rebase")])

    # ------------------------------------------- unattended (homebase tick)

    def unattended(self, private=True, listed=True):
        """Run the action as `homebase tick` does.  `private` puts work on the
        private list; `listed=False` leaves the list file out altogether."""
        listing = self.top / "dot_files" / "private" / "mrconfig"
        if listed:
            listing.parent.mkdir(parents=True, exist_ok=True)
            sections = ["elsewhere", "work-other"] + (["work"] if private else [])
            listing.write_text("".join("[%s]\ncheckout = true\n" % name for name in sections))
        return subprocess.run(["sh", "-c", ACTION, "sh"], cwd=self.work, capture_output=True, text=True,
                              env=dict(self.env, MR_REPO=str(self.work), MR_PUSHAHEAD_UNATTENDED="1"))

    def test_unattended_pushes_a_private_repo(self):
        ours = self.commit(self.work, "g", "ours\n", "we edit g")
        result = self.unattended()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.remote_tip(), ours)

    def test_unattended_leaves_a_repo_off_the_private_list(self):
        before = self.remote_tip()
        self.commit(self.work, "g", "ours\n", "we edit g")
        for result in (self.unattended(private=False), self.unattended(listed=False)):
            self.assertEqual((result.returncode, result.stdout, result.stderr), (0, "", ""))
        self.assertEqual(self.remote_tip(), before)
        self.assertEqual(self.failures(), [])

    def test_unattended_does_not_rebase_or_merge(self):
        ours = self.commit(self.work, "g", "ours\n", "we edit g")
        theirs = self.remote_moves("h", "theirs\n")
        result = self.unattended()
        self.assertNotEqual(result.returncode, 0)
        self.assert_untouched(ours)
        self.assertEqual(self.remote_tip(), theirs)
        self.assertEqual(self.failures(), [(str(self.work), "main", "diverged")])

    def bumped_submodule(self):
        """A superproject whose submodule has one unpushed commit, bumped and committed.

        Returns (sub, sub_remote, sub_tip, super_tip): the local tips no remote has yet.
        """
        sub, sub_remote, _ = self.superproject()
        sub_tip = self.commit(sub, "s", "local\n", "sub local edits s")
        self.git(self.work, "add", "sub")
        self.git(self.work, "commit", "-q", "-m", "bump sub")
        return sub, sub_remote, sub_tip, self.git(self.work, "rev-parse", "HEAD")

    def test_unattended_does_not_push_an_unmarked_submodule(self):
        sub, sub_remote, _, _ = self.bumped_submodule()
        sub_before, super_before = self.remote_tip(sub_remote), self.remote_tip()
        result = self.unattended()
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual((self.remote_tip(sub_remote), self.remote_tip()), (sub_before, super_before))
        self.assertEqual(self.failures(), [(str(self.work), "main", "submodule")])

    def test_unattended_pushes_a_submodule_marked_private_then_its_parent(self):
        sub, sub_remote, sub_tip, super_tip = self.bumped_submodule()
        self.git(sub, "config", "pushahead.private", "true")
        result = self.unattended()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual((self.remote_tip(sub_remote), self.remote_tip()), (sub_tip, super_tip))
        self.assertEqual(self.failures(), [])

    def test_unattended_reads_the_mark_from_the_submodule_only(self):
        """false in the submodule, or true anywhere else (parent, ~/.gitconfig), is not a mark."""
        sub, sub_remote, _, _ = self.bumped_submodule()
        sub_before, super_before = self.remote_tip(sub_remote), self.remote_tip()
        self.git(sub, "config", "pushahead.private", "false")
        self.git(self.work, "config", "pushahead.private", "true")
        self.git(self.work, "config", "--global", "pushahead.private", "true")
        result = self.unattended()
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual((self.remote_tip(sub_remote), self.remote_tip()), (sub_before, super_before))
        self.assertEqual(self.failures(), [(str(self.work), "main", "submodule")])

    def test_unattended_pushes_the_marked_submodule_and_holds_the_parent_for_the_unmarked_one(self):
        marked, marked_remote, marked_tip, _ = self.bumped_submodule()
        unmarked, unmarked_remote, _ = self.superproject("open")
        unmarked_before = self.remote_tip(unmarked_remote)
        super_before = self.remote_tip()
        self.commit(unmarked, "s", "local\n", "open local edits s")
        self.commit(self.work, "g", "ours\n", "we edit g")
        self.git(marked, "config", "pushahead.private", "true")
        result = self.unattended()
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(self.remote_tip(marked_remote), marked_tip)
        self.assertEqual((self.remote_tip(unmarked_remote), self.remote_tip()), (unmarked_before, super_before))
        self.assertEqual(self.failures(), [(str(self.work), "main", "submodule")])
        self.assertIn("open", result.stderr)

    def test_same_failure_is_recorded_once(self):
        self.commit(self.work, "g", "ours\n", "we edit g")
        self.remote_moves("h", "theirs\n")
        for _ in range(3):
            self.assertIn("the remote has 1 new commit", self.unattended().stderr)
        self.assertEqual(self.failures(), [(str(self.work), "main", "diverged")])
        self.commit(self.work, "g", "more\n", "we edit g again")
        self.unattended()
        self.assertEqual(len(self.failures()), 2, "a new commit is a new state, recorded again")


if __name__ == "__main__":
    unittest.main()
