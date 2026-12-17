#!/usr/bin/env python3
"""Tests for bin/mr-register-worktree, in a throwaway HOME (touches no real config)."""
import os
import subprocess
import sys
import tempfile

SCRIPT = os.path.join(os.path.dirname(__file__), "..", "..", "bin", "mr-register-worktree")


def run(home, cwd, *args):
    env = dict(os.environ, HOME=home, GIT_CONFIG_GLOBAL="/dev/null")
    return subprocess.run([sys.executable, SCRIPT, *args], cwd=cwd, env=env,
                          capture_output=True, text=True)


def git(cwd, *args):
    subprocess.run(["git", "-C", cwd, "-c", "user.name=t", "-c", "user.email=t@t", *args],
                   check=True, capture_output=True)


def check(name, condition):
    print(("ok   " if condition else "FAIL ") + name)
    return condition


with tempfile.TemporaryDirectory() as raw:
    home = os.path.realpath(raw)
    parent = os.path.join(home, "Repos", "enveloped")
    primary = os.path.join(parent, "ENVELOPE_MAIN")
    worktree = os.path.join(parent, "eLIM")
    plain = os.path.join(home, "Repos", "plain")
    os.makedirs(primary)
    os.makedirs(plain)
    for repo in (primary, plain):
        git(repo, "init", "-q", "-b", "main")
        git(repo, "commit", "-q", "--allow-empty", "-m", "x")
    git(primary, "worktree", "add", "-q", "-b", "LIM", worktree)
    local = os.path.join(home, ".mrconfig.local")

    results = []
    plain_run = run(home, plain)
    results.append(check("a plain checkout exits 3 (mr register takes over)", plain_run.returncode == 3))
    results.append(check("the primary checkout exits 3", run(home, primary).returncode == 3))

    first = run(home, worktree)
    text = open(local).read() if os.path.exists(local) else ""
    results.append(check("a worktree is written", first.returncode == 0 and "[Repos/enveloped/eLIM]" in text))
    results.append(check("with mr-worktree-add off the sibling primary",
                         "checkout = \"$HOME/dot_files/bin/mr-worktree-add\" \"$MR_REPO/../ENVELOPE_MAIN\" \"$MR_REPO\" 'LIM'" in text))
    results.append(check("and not a clone", "git clone" not in text))
    results.append(check("with an update line that adds the worktree, then pulls (mr skips existing dirs on checkout)",
                         "update = \"$HOME/dot_files/bin/mr-worktree-add\" \"$MR_REPO/../ENVELOPE_MAIN\" \"$MR_REPO\" 'LIM' && git pull" in text))

    old_form = text.split("update = ")[0]
    with open(local, "w") as handle:
        handle.write(old_form)
    upgraded = run(home, worktree)
    results.append(check("a section with only the old checkout line gets the update line",
                         upgraded.returncode == 0 and "update = " in open(local).read()))
    with open(local, "w") as handle:
        handle.write(text)

    again = run(home, worktree)
    results.append(check("registering twice changes nothing",
                         again.returncode == 0 and open(local).read() == text))

    with open(local, "w") as handle:
        handle.write("[Repos/enveloped/eLIM]\ncheckout = git clone 'x' 'eLIM'\n")
    fixed = run(home, worktree)
    results.append(check("a wrong existing entry is replaced",
                         fixed.returncode == 0 and "mr-worktree-add" in open(local).read()
                         and "git clone" not in open(local).read()))

    # Primary listed in the private config: the worktree goes there, the stale local copy goes.
    private = os.path.join(home, "dot_files", "private", "mrconfig")
    os.makedirs(os.path.dirname(private))
    with open(private, "w") as handle:
        handle.write("[Repos/enveloped/ENVELOPE_MAIN]\norder = 5\ncheckout = git clone 'u' 'ENVELOPE_MAIN'\n")
    with open(local, "w") as handle:
        handle.write("[Repos/enveloped/eLIM]\ncheckout = git clone 'x' 'eLIM'\n\n[Repos/other]\ncheckout = y\n")
    shared = run(home, worktree)
    results.append(check("a worktree of a privately listed primary goes to private/mrconfig",
                         shared.returncode == 0 and "[Repos/enveloped/eLIM]" in open(private).read()
                         and "mr-worktree-add" in open(private).read()))
    results.append(check("and the stale host-only entry is removed, others kept",
                         "eLIM" not in open(local).read() and "[Repos/other]" in open(local).read()))
    results.append(check("--local keeps it host-only",
                         run(home, worktree, "--local").returncode == 0 and "eLIM" in open(local).read()))

    # A second full clone of the same remote next to the primary is refused.
    remote = os.path.join(home, "remote.git")
    git(home, "init", "-q", "--bare", remote)
    git(primary, "remote", "add", "origin", remote)
    twin = os.path.join(parent, "eDup")
    subprocess.run(["git", "clone", "-q", remote, twin], check=True, capture_output=True)
    refused = run(home, twin)
    results.append(check("a separate clone of the primary's remote is refused",
                         refused.returncode not in (0, 3) and "ENVELOPE_MAIN" in refused.stderr))

    # With a remote on the primary, the line clones it first when missing.
    with open(local, "w") as handle:
        handle.write("")
    run(home, worktree, "--local")
    boot = open(local).read()
    results.append(check("the line clones the primary first when it is missing",
                         '[ -e "$MR_REPO/../ENVELOPE_MAIN/.git" ] || git clone -b main' in boot
                         and "mr-worktree-add" in boot))

    # The clone line carries the URL as configured, not as an insteadOf rule
    # rewrites it (the .gitconfig maps bitbucket.org to ssh.bitbucket.org).
    git(primary, "remote", "set-url", "origin", "git@example.org:team/repo.git")
    git(primary, "config", "url.git@mirror.example.org:.insteadOf", "git@example.org:")
    with open(local, "w") as handle:
        handle.write("")
    run(home, worktree, "--local")
    kept = open(local).read()
    results.append(check("the clone line keeps the configured URL, not the insteadOf rewrite",
                         "git@example.org:team/repo.git" in kept and "mirror.example.org" not in kept))

sys.exit(0 if all(results) else 1)
