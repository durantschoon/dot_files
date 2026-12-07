# Stage 42 REPORT — `make check` green on a Mac from any worktree

Status: DONE

- Host: minius (macOS). Worktree `/Users/durant/dot_files/.claude/worktrees/stage-42-check-green-on-mac`,
  branch `stage-42-check-green-on-mac`, base `5e367b456b0bedfffdb862e31efcd5850c78b70f`
  (`git merge-base --is-ancestor` ok, tree clean before the first edit, `core.hooksPath githooks` set).
- This report is in the same commit as the product change.

## Needs probes

```
$ make --version | head -1
GNU Make 3.81
$ /opt/homebrew/bin/python3 --version
Python 3.15.2
$ launchctl print gui/$(id -u)/com.durantschoon.radicle-node >/dev/null && echo ok
ok
$ git rev-parse --path-format=absolute --git-common-dir
/Users/durant/dot_files/.git
```

## Checklist

- [x] `tests/hygiene/session-task.py`: `load_module()` replaced by `spec_from_loader` / `module_from_spec` / `exec_module`; module name `tmux_hygiene`.
- [x] `Makefile`: `RADICLE_SERVICE_BIN :=` derived from the git common dir minus `/.git`, falling back to `$(CURDIR)`; two-line comment.
- [x] Tests 1–8 recorded; 2 (all three interpreters), 3, 4, 5, 6, 7, 8 pass.
- [x] `make -k check`: exit 2, only `check-shellcheck` fails (`ShellCheck missing`: shellcheck is not installed on minius).
- [x] Live node untouched (only `launchctl print` was run).

## Test 1 — baseline at the base (before)

```
$ make check-tmux-hygiene
Traceback (most recent call last):
  File "/Users/durant/dot_files/.claude/worktrees/stage-42-check-green-on-mac/tests/hygiene/session-task.py", line 21, in <module>
    hygiene = SourceFileLoader("tmux_hygiene", str(ROOT / "bin" / "tmux-hygiene")).load_module()
              ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
AttributeError: 'SourceFileLoader' object has no attribute 'load_module'. Did you mean '.exec_module' instead of '.load_module'?
make: *** [check-tmux-hygiene] Error 1
exit=2
$ make check-radicle
==> Radicle
    [ok] rad         : rad 1.10.3 (unknown)
    [ok] git-remote-rad: /opt/homebrew/bin/git-remote-rad
    [ok] identity    : durant did:key:z6MkishZ3s2Hqf2Q9JKi5Gth9hSSeuzs7wXHVJMXiQHyVxss
    [--] LaunchAgent : deployed plist differs from a fresh render; fix: make setup-radicle
    [ok] node        : running, 6 connected peer(s)
make: *** [check-radicle] Error 1
exit=2
$ make -pq help-text | grep ^RADICLE_SERVICE_BIN
RADICLE_SERVICE_BIN := /Users/durant/dot_files/.claude/worktrees/stage-42-check-green-on-mac/bin/radicle-node-service
```

Baseline `make -k check` (exit 2), failing targets:

```
make: *** [check-shellcheck] Error 1
make: *** [check-radicle] Error 1
make: *** [check-tmux-hygiene] Error 1
ShellCheck missing; run make install-shellcheck or make apply
```

## Tests 2–7 — after the change

Test 6 ran in a fresh directory under `/private/tmp` (not in any git repo; the `fatal:` line
is `git rev-parse` run there to prove it), deleted afterwards.

```
== T2
$ /opt/homebrew/bin/python3 --version: Python 3.15.2
$ /opt/homebrew/bin/python3 tests/hygiene/session-task.py
........
----------------------------------------------------------------------
Ran 8 tests in 0.020s

OK
exit=0
$ /Users/durant/.pyenv/shims/python3 --version: Python 3.12.0
$ /Users/durant/.pyenv/shims/python3 tests/hygiene/session-task.py
........
----------------------------------------------------------------------
Ran 8 tests in 0.022s

OK
exit=0
$ /usr/bin/python3 --version: Python 3.9.6
$ /usr/bin/python3 tests/hygiene/session-task.py
........
----------------------------------------------------------------------
Ran 8 tests in 0.025s

OK
exit=0
== T3
$ make check-tmux-hygiene
........
----------------------------------------------------------------------
Ran 8 tests in 0.020s

OK
exit=0
== T4
$ make check-radicle
==> Radicle
    [ok] rad         : rad 1.10.3 (unknown)
    [ok] git-remote-rad: /opt/homebrew/bin/git-remote-rad
    [ok] identity    : durant did:key:z6MkishZ3s2Hqf2Q9JKi5Gth9hSSeuzs7wXHVJMXiQHyVxss
    [ok] LaunchAgent : com.durantschoon.radicle-node running
    [ok] node        : running, 7 connected peer(s)
exit=0
== T5
$ make -pq help-text | grep '^RADICLE_SERVICE_BIN'
RADICLE_SERVICE_BIN := /Users/durant/dot_files/bin/radicle-node-service
== T6
fatal: not a git repository (or any of the parent directories): .git
$ cd /private/tmp/stage42-fallback-22474 && make -f /private/tmp/stage42-fallback-22474/Makefile.copy -pq help-text | grep '^RADICLE_SERVICE_BIN'
RADICLE_SERVICE_BIN := /private/tmp/stage42-fallback-22474/bin/radicle-node-service
== T7
$ sh tests/radicle-smoke.sh
radicle-smoke: ok
exit=0
```

Test 4 before/after:

```
before: [--] LaunchAgent : deployed plist differs from a fresh render; fix: make setup-radicle   (exit 2)
after:  [ok] LaunchAgent : com.durantschoon.radicle-node running                                 (exit 0)
```

Test 1 before/after (`make check-tmux-hygiene`):

```
before: AttributeError: 'SourceFileLoader' object has no attribute 'load_module'. ...   (exit 2)
after:  Ran 8 tests ... OK                                                              (exit 0)
```

## Test 8 — live node, before and after everything

```
$ launchctl print gui/$(id -u)/com.durantschoon.radicle-node | grep -E 'state =|pid ='
--- before
	state = running
	pid = 36231
		state = active
		state = active
	job state = running
--- after
	state = running
	pid = 36231
		state = active
		state = active
	job state = running
```

`diff` of the two: identical.

## Definition of Done — `make -k check` from the worktree (final)

Exit status 2. Failing targets:

```
make: *** [check-shellcheck] Error 1
ShellCheck missing; run make install-shellcheck or make apply
```

The only failure is `check-shellcheck` with `ShellCheck missing`: shellcheck is not installed
on this host (an install, out of scope; nothing was installed). `check-radicle` and
`check-tmux-hygiene` no longer fail.

## git diff --stat

```
 Makefile                      | 4 +++-
 tests/hygiene/session-task.py | 6 +++++-
 2 files changed, 8 insertions(+), 2 deletions(-)
 docs/stages/stage-42-REPORT.md | (this file)
```

## Deviations

1. `tests/hygiene/session-task.py` also gains `import importlib.util` (one line, beside the
   existing `from importlib.machinery import SourceFileLoader`). The prompt's three loader
   lines call `importlib.util`, which the file did not import; without it the fix cannot run.
   I counted it as a loader line. The `spec_from_loader(...)` call is wrapped over two lines.
2. Makefile implementation: `$(or $(patsubst %/.git,%,$(shell git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)),$(CURDIR))/bin/radicle-node-service`.
   `2>/dev/null` silences git's `fatal: not a git repository` in the fallback case.
3. Test 2's third interpreter (`/usr/bin/python3`, 3.9.6, informational) also prints `OK`.
4. Test 6's scratch directory was `/private/tmp/stage42-fallback-22474` (the prompt's
   suggested location, not the session scratchpad), removed after the run.

## Open questions

1. Git older than 2.31 does not know `--path-format`; it would print the option text back
   followed by a relative path, and `RADICLE_SERVICE_BIN` would come out wrong rather than
   falling back. Every current host has a newer git; not handled.
2. A checkout path containing spaces would be split by make's word functions (`patsubst`);
   `$(CURDIR)` had the same limitation in other targets.
3. When dot_files is checked out as a submodule, the common dir is `<super>/.git/modules/<name>`,
   which does not end in `/.git`; the result would then name a path under `.git/modules`.
   Not a current use.
4. `check-shellcheck` remains red on minius until shellcheck is installed (`make install-shellcheck`), not done here.
