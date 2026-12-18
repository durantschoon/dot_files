#!/usr/bin/env python3
"""Tests for bin/mr-worktree-add, against throwaway repos (touches no real config)."""
import glob
import os
import subprocess
import sys
import tempfile

SCRIPT = os.path.join(os.path.dirname(__file__), "..", "..", "bin", "mr-worktree-add")
ENV = dict(os.environ, GIT_CONFIG_GLOBAL="/dev/null", GIT_CONFIG_SYSTEM="/dev/null",
           GIT_AUTHOR_NAME="t", GIT_AUTHOR_EMAIL="t@t",
           GIT_COMMITTER_NAME="t", GIT_COMMITTER_EMAIL="t@t")


def git(cwd, *args):
    subprocess.run(["git", "-C", cwd, *args], check=True, capture_output=True, env=ENV)


def add(primary, target, branch):
    return subprocess.run(["sh", SCRIPT, primary, target, branch], capture_output=True,
                          text=True, env=ENV)


def write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as handle:
        handle.write(text)


def check(name, condition):
    print(("ok   " if condition else "FAIL ") + name)
    return condition


with tempfile.TemporaryDirectory() as raw:
    root = os.path.realpath(raw)
    remote = os.path.join(root, "remote.git")
    primary = os.path.join(root, "enveloped", "ENVELOPE_MAIN")
    other = os.path.join(root, "other")
    subprocess.run(["git", "init", "-q", "--bare", "-b", "main", remote], check=True, env=ENV)
    subprocess.run(["git", "clone", "-q", remote, primary], check=True, capture_output=True, env=ENV)
    write(os.path.join(primary, "README"), "tracked\n")
    git(primary, "add", "README")
    git(primary, "commit", "-q", "-m", "init")
    git(primary, "push", "-q", "origin", "main")
    for name in ("one", "two", "three", "four", "five"):
        git(primary, "branch", name)

    def target(name):
        return os.path.join(root, "enveloped", "e" + name)

    results = []

    # A missing path: plain add.
    done = add(primary, target("one"), "one")
    results.append(check("a missing path gets the worktree",
                         done.returncode == 0 and os.path.isfile(os.path.join(target("one"), "README"))))

    # Repeating it changes nothing.
    again = add(primary, target("one"), "one")
    results.append(check("an existing worktree of the primary is left alone",
                         again.returncode == 0 and "already a worktree" in again.stdout))

    # An empty directory is fine as it is.
    os.makedirs(target("two"))
    done = add(primary, target("two"), "two")
    results.append(check("an empty directory gets the worktree",
                         done.returncode == 0 and os.path.isfile(os.path.join(target("two"), "README"))))

    # The geeeks case: an agent record in PATH/logs before the worktree exists.
    write(os.path.join(target("three"), "logs", "fable.task"), "agent record\n")
    done = add(primary, target("three"), "three")
    kept = os.path.join(target("three"), "logs", "fable.task")
    results.append(check("a directory holding an agent's logs/ gets the worktree",
                         done.returncode == 0 and os.path.isfile(os.path.join(target("three"), "README"))))
    results.append(check("and the logs/ come back untouched",
                         os.path.isfile(kept) and open(kept).read() == "agent record\n"))
    results.append(check("with nothing set aside left over",
                         not glob.glob(target("three") + ".aside.*")
                         and not glob.glob(target("three") + ".collision-*")))

    # A leftover with the same name as a tracked file is kept, not overwritten.
    write(os.path.join(target("four"), "README"), "mine, not the repo's\n")
    write(os.path.join(target("four"), "notes.txt"), "keep\n")
    done = add(primary, target("four"), "four")
    collisions = glob.glob(target("four") + ".collision-*")
    results.append(check("a name clash does not overwrite the tracked file",
                         done.returncode == 0 and open(os.path.join(target("four"), "README")).read() == "tracked\n"))
    results.append(check("the clashing file is kept in a collision directory and named",
                         len(collisions) == 1
                         and open(os.path.join(collisions[0], "README")).read() == "mine, not the repo's\n"
                         and "README" in done.stderr))
    results.append(check("the non-clashing file still moves back",
                         open(os.path.join(target("four"), "notes.txt")).read() == "keep\n"))

    # A branch that exists only on the remote is fetched, then checked out.
    subprocess.run(["git", "clone", "-q", remote, other], check=True, capture_output=True, env=ENV)
    git(other, "checkout", "-q", "-b", "remote-only")
    write(os.path.join(other, "extra"), "x\n")
    git(other, "add", "extra")
    git(other, "commit", "-q", "-m", "extra")
    git(other, "push", "-q", "origin", "remote-only")
    done = add(primary, target("remote-only"), "remote-only")
    results.append(check("a branch only on the remote is fetched and checked out",
                         done.returncode == 0 and os.path.isfile(os.path.join(target("remote-only"), "extra"))))

    # The checkout lines name the primary through the target ($MR_REPO/../ENVELOPE_MAIN),
    # which is set aside while the worktree is added: that path must still resolve.
    write(os.path.join(target("five"), "logs", "y.task"), "agent\n")
    done = add(os.path.join(target("five"), "..", "ENVELOPE_MAIN"), target("five"), "five")
    results.append(check("a primary named through the target still resolves while it is set aside",
                         done.returncode == 0 and os.path.isfile(os.path.join(target("five"), "README"))
                         and os.path.isfile(os.path.join(target("five"), "logs", "y.task"))))

    # A failing add (no such branch) puts everything back where it was.
    write(os.path.join(target("nope"), "logs", "x.task"), "stay\n")
    done = add(primary, target("nope"), "no-such-branch")
    results.append(check("a failed add exits non-zero",
                         done.returncode != 0))
    results.append(check("and the directory is exactly as it was",
                         open(os.path.join(target("nope"), "logs", "x.task")).read() == "stay\n"
                         and not glob.glob(target("nope") + ".aside.*")))

sys.exit(0 if all(results) else 1)
