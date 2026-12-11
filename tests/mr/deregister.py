#!/usr/bin/env python3
"""Run bin/mr-deregister against throwaway mr configs and git repos.

Every path the script touches is moved into a temporary directory with its
MR_DEREGISTER_* overrides: a fake HOME holding the repos, and the public,
private and local config files.  The safety check is the real
bin/git-safe-to-delete with --no-fetch, so no network and no mr binary are
needed.  A repo is made "safe" by giving it a local bare `origin' and pushing
everything to it.

  python3 tests/mr/deregister.py -v
"""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "bin" / "mr-deregister"
SAFE = f"{ROOT / 'bin' / 'git-safe-to-delete'} --no-fetch"

# A git environment that works in a clean account and ignores the user's own
# configuration (global hooks, signing, templates).
GIT_ENV = {
    "GIT_AUTHOR_NAME": "Test", "GIT_AUTHOR_EMAIL": "test@example.invalid",
    "GIT_COMMITTER_NAME": "Test", "GIT_COMMITTER_EMAIL": "test@example.invalid",
    "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": os.devnull,
    "GIT_CONFIG_COUNT": "3",
    "GIT_CONFIG_KEY_0": "commit.gpgsign", "GIT_CONFIG_VALUE_0": "false",
    "GIT_CONFIG_KEY_1": "init.defaultBranch", "GIT_CONFIG_VALUE_1": "main",
    "GIT_CONFIG_KEY_2": "tag.gpgsign", "GIT_CONFIG_VALUE_2": "false",
}

# The public config used by most tests: a banner, sections with and without
# attached comments, and a comment block that belongs to the NEXT section.
PUBLIC = """\
# ------------------------------------------------------------
# Public repos
# ------------------------------------------------------------

[DEFAULT]
lib = true

# The first repo.
[Repos/first]
checkout = git clone x first

# About old-thing,
# over two lines.
[Repos/old-thing]
checkout = git clone x old-thing
update = git pull
# About after: belongs to the next section.
[Repos/after]
checkout = git clone x after

# ------------------------------------------------------------
# Another banner
# ------------------------------------------------------------
[Repos/last]
checkout = git clone x last
"""

PUBLIC_WITHOUT_OLD_THING = """\
# ------------------------------------------------------------
# Public repos
# ------------------------------------------------------------

[DEFAULT]
lib = true

# The first repo.
[Repos/first]
checkout = git clone x first

# About after: belongs to the next section.
[Repos/after]
checkout = git clone x after

# ------------------------------------------------------------
# Another banner
# ------------------------------------------------------------
[Repos/last]
checkout = git clone x last
"""

SECTION_LINES = [
    "# About old-thing,",
    "# over two lines.",
    "[Repos/old-thing]",
    "checkout = git clone x old-thing",
    "update = git pull",
]


def section(name):
    """A minimal mr section for name, with a blank line after it."""
    return f"[{name}]\ncheckout = git clone x {os.path.basename(name)}\n\n"


class Deregister(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = Path(os.path.realpath(self.tmp.name))
        self.home = self.root / "home"
        (self.home / "Repos").mkdir(parents=True)
        self.configs = self.root / "configs"
        self.configs.mkdir()
        self.public = self.configs / "public"
        self.private = self.configs / "private"
        self.local = self.configs / "local"
        self.env = dict(os.environ, **GIT_ENV,
                        MR_DEREGISTER_HOME=str(self.home),
                        MR_DEREGISTER_PUBLIC=str(self.public),
                        MR_DEREGISTER_PRIVATE=str(self.private),
                        MR_DEREGISTER_LOCAL=str(self.local),
                        MR_DEREGISTER_SAFE=SAFE)

    # ------------------------------------------------------------ helpers

    def git(self, *args, cwd=None, check=True):
        """Run git in the test environment; return stdout stripped."""
        result = subprocess.run(["git", *args], cwd=cwd, env=self.env,
                                capture_output=True, text=True)
        if check and result.returncode != 0:
            self.fail(f"git {' '.join(args)} failed: {result.stderr}")
        return result.stdout.strip()

    def run_script(self, *args):
        """Run mr-deregister from a neutral directory; return the CompletedProcess."""
        return subprocess.run([str(SCRIPT), *args], cwd=self.root, env=self.env,
                              capture_output=True, text=True)

    def bare(self, name):
        """A bare repo under the temp root, to stand in for a remote."""
        path = self.root / "remotes" / f"{name}.git"
        path.parent.mkdir(exist_ok=True)
        self.git("init", "-q", "--bare", str(path))
        return path

    def safe_repo(self, name):
        """home/Repos/name: a clone of a fresh bare origin, one commit, all pushed."""
        remote = self.bare(name)
        folder = self.home / "Repos" / name
        self.git("clone", "-q", str(remote), str(folder))
        (folder / "README").write_text(f"{name}\n")
        self.git("add", "README", cwd=folder)
        self.git("commit", "-q", "-m", "initial", cwd=folder)
        self.git("push", "-q", "-u", "origin", "main", cwd=folder)
        return folder

    def config_repo(self, path, text, remote=False):
        """Make path's directory a git repo holding path with text committed; optionally pushed to a bare remote."""
        directory = path.parent / (path.name + "-repo")
        self.git("init", "-q", str(directory))
        if remote:
            self.git("remote", "add", "origin", str(self.bare(path.name + "-config")), cwd=directory)
        real = directory / "mrconfig"
        real.write_text(text)
        self.git("add", "mrconfig", cwd=directory)
        self.git("commit", "-q", "-m", "add mrconfig", cwd=directory)
        if remote:
            self.git("push", "-q", "-u", "origin", "main", cwd=directory)
        return directory, real

    def assert_status(self, result, status):
        self.assertEqual(result.returncode, status,
                         f"exit {result.returncode}\nstdout:\n{result.stdout}\nstderr:\n{result.stderr}")

    # ------------------------------------------------------------ 1. dry run

    def test_dry_run_changes_nothing_and_lists_the_section(self):
        self.public.write_text(PUBLIC)
        folder = self.safe_repo("old-thing")
        result = self.run_script("old-thing")
        self.assert_status(result, 0)
        self.assertEqual(self.public.read_text(), PUBLIC)
        self.assertTrue(folder.is_dir())
        listed = [line[len("    - "):] for line in result.stdout.splitlines() if line.startswith("    - ")]
        self.assertEqual(listed, SECTION_LINES)
        self.assertIn("dry run", result.stdout)

    def test_dry_run_with_delete_keeps_the_folder(self):
        self.public.write_text(PUBLIC)
        folder = self.safe_repo("old-thing")
        result = self.run_script("old-thing", "--delete")
        self.assert_status(result, 0)
        self.assertEqual(self.public.read_text(), PUBLIC)
        self.assertTrue((folder / "README").is_file())

    # ------------------------------------------------------------ 2. what is removed

    def test_yes_removes_section_and_its_comment_only(self):
        self.public.write_text(PUBLIC)
        self.safe_repo("old-thing")
        result = self.run_script("old-thing", "--yes")
        self.assert_status(result, 0)
        self.assertEqual(self.public.read_text(), PUBLIC_WITHOUT_OLD_THING)

    def test_comment_running_on_from_the_section_above_is_kept_and_named(self):
        # "# About after" follows old-thing's body with no blank line: it may
        # end old-thing as well as introduce after, so removing after keeps it.
        self.public.write_text(PUBLIC)
        result = self.run_script("after", "--yes", "--no-fetch")
        self.assert_status(result, 0)
        self.assertIn("kept lines 17-17", result.stdout)
        self.assertIn("= # About after: belongs to the next section.", result.stdout)
        text = self.public.read_text()
        self.assertIn("update = git pull\n# About after: belongs to the next section.\n\n", text)
        self.assertNotIn("[Repos/after]", text)
        self.assertNotIn("checkout = git clone x after", text)
        self.assertIn("# Another banner", text)
        self.assertEqual(text.count("# ------------------------------------------------------------"), 4)

    def test_banner_and_free_comment_below_a_section_stay(self):
        self.public.write_text("""\
[Repos/gone]
checkout = git clone x gone

# A note standing on its own.

# ----------
# Group
# ----------
[Repos/next]
checkout = git clone x next
""")
        self.assert_status(self.run_script("gone", "--yes", "--no-fetch"), 0)
        self.assertEqual(self.public.read_text(), """\
# A note standing on its own.

# ----------
# Group
# ----------
[Repos/next]
checkout = git clone x next
""")

    def test_section_under_a_banner_keeps_the_banner(self):
        self.public.write_text(PUBLIC)
        result = self.run_script("last", "--yes")
        self.assert_status(result, 0)
        self.assertEqual(self.public.read_text(), PUBLIC[:PUBLIC.index("[Repos/last]")])

    def test_removal_leaves_at_most_one_blank_line(self):
        self.public.write_text("[Repos/a]\nx = 1\n\n# about b\n[Repos/b]\ny = 2\n\n[Repos/c]\nz = 3\n")
        self.assert_status(self.run_script("b", "--yes"), 0)
        self.assertEqual(self.public.read_text(), "[Repos/a]\nx = 1\n\n[Repos/c]\nz = 3\n")

    def test_first_section_in_file(self):
        self.public.write_text("# about a\n[Repos/a]\nx = 1\n\n[Repos/b]\ny = 2\n")
        self.assert_status(self.run_script("a", "--yes"), 0)
        self.assertEqual(self.public.read_text(), "[Repos/b]\ny = 2\n")

    # ------------------------------------------------------------ 3. committing by label

    def test_private_is_committed_and_pushed(self):
        directory, real = self.config_repo(self.private, PUBLIC, remote=True)
        self.env["MR_DEREGISTER_PRIVATE"] = str(real)
        self.assert_status(self.run_script("old-thing", "--yes"), 0)
        self.assertEqual(real.read_text(), PUBLIC_WITHOUT_OLD_THING)
        self.assertEqual(self.git("status", "--porcelain", cwd=directory), "")
        self.assertEqual(self.git("log", "-1", "--format=%s", cwd=directory),
                         "mrconfig: deregister Repos/old-thing")
        self.assertEqual(self.git("rev-parse", "HEAD", cwd=directory),
                         self.git("rev-parse", "origin/main", cwd=directory))
        remote = self.root / "remotes" / "private-config.git"
        self.assertEqual(self.git("rev-parse", "main", cwd=remote),
                         self.git("rev-parse", "HEAD", cwd=directory))

    def test_private_no_push(self):
        directory, real = self.config_repo(self.private, PUBLIC, remote=True)
        self.env["MR_DEREGISTER_PRIVATE"] = str(real)
        self.assert_status(self.run_script("old-thing", "--yes", "--no-push"), 0)
        self.assertEqual(self.git("rev-list", "--count", "origin/main..HEAD", cwd=directory), "1")

    def test_public_is_committed_not_pushed(self):
        directory, real = self.config_repo(self.public, PUBLIC, remote=True)
        self.env["MR_DEREGISTER_PUBLIC"] = str(real)
        remote = self.root / "remotes" / "public-config.git"
        before = self.git("rev-parse", "main", cwd=remote)
        self.assert_status(self.run_script("old-thing", "--yes"), 0)
        self.assertEqual(real.read_text(), PUBLIC_WITHOUT_OLD_THING)
        self.assertEqual(self.git("status", "--porcelain", cwd=directory), "")
        self.assertEqual(self.git("log", "-1", "--format=%s", cwd=directory),
                         "mrconfig: deregister Repos/old-thing")
        self.assertEqual(self.git("rev-parse", "main", cwd=remote), before)

    def test_local_is_never_committed(self):
        directory, real = self.config_repo(self.local, PUBLIC)
        self.env["MR_DEREGISTER_LOCAL"] = str(real)
        head = self.git("rev-parse", "HEAD", cwd=directory)
        self.assert_status(self.run_script("old-thing", "--yes"), 0)
        self.assertEqual(real.read_text(), PUBLIC_WITHOUT_OLD_THING)
        self.assertEqual(self.git("rev-parse", "HEAD", cwd=directory), head)
        self.assertEqual(self.git("status", "--porcelain", cwd=directory), "M mrconfig")

    def test_no_commit_edits_only(self):
        directory, real = self.config_repo(self.public, PUBLIC)
        self.env["MR_DEREGISTER_PUBLIC"] = str(real)
        head = self.git("rev-parse", "HEAD", cwd=directory)
        self.assert_status(self.run_script("old-thing", "--yes", "--no-commit"), 0)
        self.assertEqual(real.read_text(), PUBLIC_WITHOUT_OLD_THING)
        self.assertEqual(self.git("rev-parse", "HEAD", cwd=directory), head)

    def test_section_in_two_files_is_removed_from_both(self):
        self.public.write_text(PUBLIC)
        self.local.write_text(section("Repos/old-thing"))
        self.assert_status(self.run_script("old-thing", "--yes"), 0)
        self.assertEqual(self.public.read_text(), PUBLIC_WITHOUT_OLD_THING)
        self.assertEqual(self.local.read_text(), "")

    # ------------------------------------------------------------ 4. uncommitted changes

    def test_file_with_other_uncommitted_change_is_not_committed(self):
        directory, real = self.config_repo(self.public, PUBLIC)
        self.env["MR_DEREGISTER_PUBLIC"] = str(real)
        real.write_text(PUBLIC + "\n[Repos/unrelated]\nx = 1\n")
        head = self.git("rev-parse", "HEAD", cwd=directory)
        self.assert_status(self.run_script("old-thing", "--yes"), 0)
        self.assertEqual(real.read_text(), PUBLIC_WITHOUT_OLD_THING + "\n[Repos/unrelated]\nx = 1\n")
        self.assertEqual(self.git("rev-parse", "HEAD", cwd=directory), head)
        self.assertEqual(self.git("status", "--porcelain", cwd=directory), "M mrconfig")

    def test_other_staged_file_is_not_swept_into_the_commit(self):
        directory, real = self.config_repo(self.public, PUBLIC)
        self.env["MR_DEREGISTER_PUBLIC"] = str(real)
        (directory / "other").write_text("staged elsewhere\n")
        self.git("add", "other", cwd=directory)
        self.assert_status(self.run_script("old-thing", "--yes"), 0)
        self.assertEqual(self.git("show", "--name-only", "--format=", "HEAD", cwd=directory), "mrconfig")
        self.assertEqual(self.git("status", "--porcelain", cwd=directory), "A  other")

    # ------------------------------------------------------------ 5. unsafe repos

    def unsafe_cases(self):
        """(label, folder) for a repo with an unpushed commit and one with a stash."""
        unpushed = self.safe_repo("unpushed")
        (unpushed / "README").write_text("more\n")
        self.git("commit", "-q", "-am", "local only", cwd=unpushed)
        stashed = self.safe_repo("stashed")
        (stashed / "README").write_text("work in progress\n")
        self.git("stash", "-q", cwd=stashed)
        self.assertTrue(self.git("stash", "list", cwd=stashed))
        return [("unpushed", unpushed), ("stashed", stashed)]

    def test_unsafe_repo(self):
        for name, folder in self.unsafe_cases():
            with self.subTest(name=name):
                text = PUBLIC + "\n" + section(f"Repos/{name}")
                self.public.write_text(text)
                head = self.git("rev-parse", "HEAD", cwd=folder)
                stashes = self.git("stash", "list", cwd=folder)

                refused = self.run_script(name, "--yes")
                self.assert_status(refused, 1)
                self.assertIn("refused", refused.stdout)
                self.assertEqual(self.public.read_text(), text)

                for args in (["--delete", "--yes"], ["--delete", "--force", "--yes"]):
                    result = self.run_script(name, *args)
                    self.assert_status(result, 1)
                    self.assertEqual(self.public.read_text(), text)

                forced = self.run_script(name, "--force", "--yes")
                self.assert_status(forced, 0)
                self.assertEqual(self.public.read_text(), PUBLIC)
                self.assertEqual(self.git("rev-parse", "HEAD", cwd=folder), head)
                self.assertEqual(self.git("stash", "list", cwd=folder), stashes)

    def test_repo_without_origin_is_unsafe(self):
        folder = self.home / "Repos" / "lonely"
        self.git("init", "-q", str(folder))
        self.public.write_text(section("Repos/lonely"))
        self.assert_status(self.run_script("lonely", "--yes"), 1)
        self.assert_status(self.run_script("lonely", "--delete", "--force", "--yes"), 1)
        self.assertTrue((folder / ".git").is_dir())

    # ------------------------------------------------------------ 6, 7. deleting

    def test_failed_private_push_exits_1_and_keeps_the_folder(self):
        # A private list whose repo has no remote: the commit is made, the push fails.
        directory, real = self.config_repo(self.private, PUBLIC, remote=False)
        self.env["MR_DEREGISTER_PRIVATE"] = str(real)
        folder = self.safe_repo("old-thing")
        result = self.run_script("old-thing", "--delete", "--yes")
        self.assert_status(result, 1)
        self.assertIn("push FAILED", result.stdout)
        self.assertIn("not deleted", result.stdout)
        self.assertNotIn("Traceback", result.stdout + result.stderr)
        self.assertTrue(folder.exists())
        self.assertEqual(real.read_text(), PUBLIC_WITHOUT_OLD_THING)
        self.assertEqual(self.git("log", "-1", "--format=%s", cwd=directory),
                         "mrconfig: deregister Repos/old-thing")

    def test_delete_safe_clone(self):
        self.public.write_text(PUBLIC)
        folder = self.safe_repo("old-thing")
        self.assert_status(self.run_script("old-thing", "--delete", "--yes"), 0)
        self.assertFalse(folder.exists())
        self.assertEqual(self.public.read_text(), PUBLIC_WITHOUT_OLD_THING)

    def test_delete_locked_worktree(self):
        main = self.safe_repo("main-repo")
        worktree = self.home / "Repos" / "feature"
        self.git("worktree", "add", "-q", "-b", "feature", str(worktree), cwd=main)
        self.git("push", "-q", "-u", "origin", "feature", cwd=worktree)
        self.git("worktree", "lock", "--reason", "test", str(worktree), cwd=main)
        self.public.write_text(section("Repos/main-repo") + section("Repos/feature"))
        result = self.run_script("feature", "--delete", "--yes")
        self.assert_status(result, 0)
        self.assertIn("worktree", result.stdout)
        self.assertFalse(worktree.exists())
        self.assertNotIn(str(worktree), self.git("worktree", "list", cwd=main))
        self.assertEqual(self.git("worktree", "list", "--porcelain", cwd=main).count("worktree "), 1)
        self.assertEqual(self.public.read_text(), section("Repos/main-repo").rstrip("\n") + "\n")

    def test_unsafe_worktree_is_not_deleted(self):
        main = self.safe_repo("main-repo")
        worktree = self.home / "Repos" / "feature"
        self.git("worktree", "add", "-q", "-b", "feature", str(worktree), cwd=main)
        self.git("push", "-q", "-u", "origin", "feature", cwd=worktree)
        (worktree / "README").write_text("unpushed\n")
        self.git("commit", "-q", "-am", "local only", cwd=worktree)
        self.public.write_text(section("Repos/feature"))
        self.assert_status(self.run_script("feature", "--delete", "--force", "--yes"), 1)
        self.assertTrue((worktree / "README").is_file())
        self.assertIn(str(worktree), self.git("worktree", "list", cwd=main))

    def test_main_repo_with_a_worktree_is_not_deleted(self):
        main = self.safe_repo("main-repo")
        worktree = self.root / "elsewhere"
        self.git("worktree", "add", "-q", "-b", "feature", str(worktree), cwd=main)
        self.git("push", "-q", "-u", "origin", "feature", cwd=worktree)
        self.public.write_text(section("Repos/main-repo"))
        self.assert_status(self.run_script("main-repo", "--delete", "--yes"), 1)
        self.assertTrue(main.is_dir())

    def test_submodule_is_never_deleted(self):
        sub_origin = self.safe_repo("sub-origin")
        parent = self.safe_repo("parent")
        self.git("-c", "protocol.file.allow=always", "submodule", "add", "-q",
                 str(self.root / "remotes" / "sub-origin.git"), "sub", cwd=parent)
        self.git("commit", "-q", "-m", "add sub", cwd=parent)
        self.git("push", "-q", cwd=parent)
        self.public.write_text(section("Repos/parent/sub"))
        result = self.run_script("sub", "--delete", "--yes")
        self.assert_status(result, 1)
        self.assertIn("submodule", result.stdout)
        self.assertTrue((parent / "sub" / "README").is_file())
        self.assertTrue(sub_origin.is_dir())

    def test_non_git_folder_is_never_deleted(self):
        folder = self.home / "Repos" / "plain"
        folder.mkdir()
        (folder / "file").write_text("keep\n")
        self.public.write_text(section("Repos/plain"))
        self.assert_status(self.run_script("plain", "--delete", "--yes"), 1)
        self.assertTrue((folder / "file").is_file())
        # Deregistering alone is allowed: the folder stays.
        self.assert_status(self.run_script("plain", "--yes"), 0)
        self.assertEqual(self.public.read_text(), "")
        self.assertTrue((folder / "file").is_file())

    # ------------------------------------------------------------ 8. lookup

    def test_lookup_by_last_name_is_case_insensitive(self):
        self.public.write_text(PUBLIC)
        self.assert_status(self.run_script("OLD-Thing", "--yes"), 0)
        self.assertEqual(self.public.read_text(), PUBLIC_WITHOUT_OLD_THING)

    def test_lookup_by_path_under_home(self):
        self.public.write_text(PUBLIC)
        folder = self.safe_repo("old-thing")
        self.assert_status(self.run_script(str(folder), "--yes"), 0)
        self.assertEqual(self.public.read_text(), PUBLIC_WITHOUT_OLD_THING)

    def test_lookup_by_full_section_name(self):
        self.public.write_text(PUBLIC)
        self.assert_status(self.run_script("Repos/old-thing", "--yes"), 0)
        self.assertEqual(self.public.read_text(), PUBLIC_WITHOUT_OLD_THING)

    def test_lookup_by_path_of_missing_folder(self):
        self.public.write_text(PUBLIC)
        self.assert_status(self.run_script(str(self.home / "Repos" / "old-thing"), "--yes"), 0)
        self.assertEqual(self.public.read_text(), PUBLIC_WITHOUT_OLD_THING)

    def test_path_outside_home_is_a_usage_error(self):
        self.public.write_text(PUBLIC)
        self.assert_status(self.run_script(str(self.root / "old-thing"), "--yes"), 2)
        self.assertEqual(self.public.read_text(), PUBLIC)

    def test_bare_name_is_a_name_even_where_a_folder_has_it(self):
        self.public.write_text(PUBLIC)
        (self.root / "old-thing").mkdir()  # in the cwd, outside HOME
        self.assert_status(self.run_script("old-thing", "--yes"), 0)
        self.assertEqual(self.public.read_text(), PUBLIC_WITHOUT_OLD_THING)

    def test_ambiguous_last_name(self):
        text = section("Repos/a/dup") + section("Repos/b/dup")
        self.public.write_text(text)
        result = self.run_script("dup", "--yes")
        self.assert_status(result, 2)
        self.assertIn("more than one", result.stderr)
        self.assertEqual(self.public.read_text(), text)

    def test_ambiguous_last_name_across_files(self):
        self.public.write_text(section("Repos/a/dup"))
        self.local.write_text(section("Repos/b/dup"))
        self.assert_status(self.run_script("dup", "--yes"), 2)

    def test_unknown_name(self):
        self.public.write_text(PUBLIC)
        self.assert_status(self.run_script("nothing-here", "--yes"), 2)
        self.assertEqual(self.public.read_text(), PUBLIC)

    def test_default_section_is_not_a_repo(self):
        self.public.write_text(PUBLIC)
        self.assert_status(self.run_script("DEFAULT", "--yes"), 2)

    def test_usage_errors(self):
        self.public.write_text(PUBLIC)
        for args in ([], ["a", "b"], ["old-thing", "--bogus"]):
            with self.subTest(args=args):
                self.assert_status(self.run_script(*args), 2)
        self.assertEqual(self.public.read_text(), PUBLIC)

    # ------------------------------------------------------------ 9. missing folder

    def test_missing_folder_removes_section_only(self):
        self.public.write_text(PUBLIC)
        self.assert_status(self.run_script("old-thing", "--delete", "--yes"), 0)
        self.assertEqual(self.public.read_text(), PUBLIC_WITHOUT_OLD_THING)

    # ------------------------------------------------------------ 10. symlinks

    def test_symlink_is_never_deleted(self):
        target = self.root / "target"
        target.mkdir()
        (target / "file").write_text("keep\n")
        link = self.home / "Repos" / "linked"
        link.symlink_to(target)
        self.public.write_text(section("Repos/linked"))
        for args in (["linked"], [str(link)]):
            with self.subTest(args=args):
                result = self.run_script(*args, "--delete", "--force", "--yes")
                self.assert_status(result, 1)
                self.assertIn("symlink", result.stdout)
                self.assertTrue(link.is_symlink())
                self.assertEqual(os.readlink(link), str(target))
                self.assertEqual((target / "file").read_text(), "keep\n")
                self.assertEqual(self.public.read_text(), section("Repos/linked"))


if __name__ == "__main__":
    unittest.main()
