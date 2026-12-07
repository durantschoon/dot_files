# Stage 41 REPORT — hermetic Radicle smoke test on macOS

Status: DONE (with one DoD caveat: `check-radicle` fails under `make -k check` when run
from a worktree, for a path reason unrelated to this change; see Deviation 1).

- Host: `minius` (Darwin), GNU Make 3.81, Python 3.12.0. `shellcheck` not installed.
- Branch: `stage-41-radicle-smoke-stubs`, base `7b3bd06fa78cd70d857811edad8c3d132bbd6175`.
- Worktree: `/Users/durant/dot_files/.claude/worktrees/stage-41-radicle-smoke-stubs`.
- Commit for the 40a relaunch to cite: the single commit on this branch with the subject
  `fix(radicle): the smoke test stubs launchctl, pkill and systemctl, so make check on macOS leaves the live node alone`
  (product change and this report in the same commit).

## Checklist

- [x] Stubs: `launchctl` (bootout/bootstrap/print), `pkill`, `systemctl`; `rad node stop`;
      `herd restart radicle-node` records `start`.
- [x] Expectations `auth` then `start` (both assertions after setup-radicle and check-radicle).
- [x] PATH assertion for all eight names before any `make`.
- [x] Header comment updated (incident sentence names only `minius`).
- [x] Makefile untouched; only `tests/radicle-smoke.sh` and this report changed.
- [x] Live node never touched (test 2).

## Needs probes (from the launch message, re-checked)

```
$ hostname; uname -s
minius
Darwin
$ make --version | head -1
GNU Make 3.81
$ echo "RAD_HOME=${RAD_HOME-unset}"
RAD_HOME=unset
```

## Test 1 — baseline (not run, by the prompt's instruction)

The broken base test was NOT run (running it boots out the live node). Baseline cited
from `docs/stages/stage-40-REPORT.md` on `main` (commit `5acf690`), lines 38–58:

```
$ make check
...
make[2]: *** [check-radicle] Error 1
make[1]: *** [setup-radicle] Error 2
radicle-smoke: setup-radicle failed
make: *** [check-radicle-tests] Error 1
exit=2

$ sh tests/radicle-smoke.sh
make[1]: *** [check-radicle] Error 1
make: *** [setup-radicle] Error 2
radicle-smoke: setup-radicle failed
```

Exit 1, last stderr line `radicle-smoke: setup-radicle failed`, as expected. That run
booted the live node out (13:15:22 to 13:16:26, per the same report).

## Test 2 — live node untouched

Before the first run of the fixed test (2026-12-07 16:32:03):

```
$ launchctl print gui/$(id -u)/com.durantschoon.radicle-node | grep -E 'state =|pid ='
	state = running
	pid = 36231
		state = active
		state = active
	job state = running
$ pgrep -x radicle-node
36231
```

After the last run (the smoke test inside `make -k check`, finished 16:33:04; re-read
16:33:25 after the last command of the session that touches Radicle):

```
	state = running
	pid = 36231
		state = active
		state = active
	job state = running
36231
```

Same state, same pid. The same lines were also read after test 3, after tests 4/5 and
after `make -k check`: identical each time. No `bootout`/`bootstrap`/`kill` was run on
the real label; the only real `launchctl` calls were the read-only `print` above (and
`check-radicle`'s own read-only `print` inside `make -k check`).

## Test 3 — fixed test passes

```
$ sh tests/radicle-smoke.sh; echo "exit=$?"
radicle-smoke: ok
exit=0
```

## Test 4 — the bootstrap safety assertion fires

Copy in the session scratchpad (not committed). `root=` pinned to the worktree; the
first `make setup-radicle` given `RADICLE_PLIST_DST="$tmp/elsewhere/x.plist"`, a path
outside `$RADICLE_SMOKE_HOME` (= `$tmp/home`), so the recipe hands that path to the
`launchctl bootstrap` stub:

```
$ diff tests/radicle-smoke.sh t4.sh
5c5
< root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
---
> root=/Users/durant/dot_files/.claude/worktrees/stage-41-radicle-smoke-stubs
156c156
< if ! make -s -C "$root" setup-radicle RADICLE_SKIP= RADICLE_NODE_BIN="$tmp/bin/radicle-node" > "$tmp/first-output"; then
---
> mkdir -p "$tmp/elsewhere"; if ! make -s -C "$root" setup-radicle RADICLE_PLIST_DST="$tmp/elsewhere/x.plist" RADICLE_SKIP= RADICLE_NODE_BIN="$tmp/bin/radicle-node" > "$tmp/first-output"; then
$ sh t4.sh; echo "exit=$?"
radicle-smoke: launchctl bootstrap of a plist outside the scratch home: /tmp/tmp.PxzfjQnaDI/elsewhere/x.plist
make: *** [setup-radicle] Error 1
radicle-smoke: launchctl bootstrap of a plist outside the scratch home: /tmp/tmp.PxzfjQnaDI/elsewhere/x.plist
exit=1
```

(First line: the stub's own stderr; last line: the test's `fail`.)

## Test 5 — the PATH assertion fires

Copy with the `pkill` stub heredoc deleted:

```
$ diff tests/radicle-smoke.sh t5.sh
5c5
< root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
---
> root=/Users/durant/dot_files/.claude/worktrees/stage-41-radicle-smoke-stubs
128,132d127
< cat > "$tmp/bin/pkill" <<'EOF'
< #!/bin/sh
< echo pkill >> "$RADICLE_SMOKE_HOME/calls"
< exit 0
< EOF
$ sh t5.sh; echo "exit=$?"
radicle-smoke: stub not first on PATH: pkill -> /usr/bin/pkill
exit=1
```

## Test 6 — `calls` is exactly `auth`, `start`; never `pkill`

Assertion lines in `tests/radicle-smoke.sh`:

```
test "$(cat "$tmp/home/calls")" = "$(printf 'auth\nstart')" || fail "setup-radicle did not authenticate and start exactly once"
...
test "$(cat "$tmp/home/calls")" = "$(printf 'auth\nstart')" || fail "check-radicle ran auth or start"
...
# No recipe may reach pkill: the test never simulates a hand-started node.
! grep -qx pkill "$tmp/home/calls" || fail "a recipe ran pkill"
```

The exact-equality checks after part 4 already exclude `pkill`; the explicit `grep`
runs after part 5/6 (before part 7 truncates `calls`), so it also covers the part 5
path through `rad node stop || pkill`. Part 7 asserts `calls` stays empty. Test 3 passed,
so all hold.

## Test 7 — `make check-radicle-tests`

```
$ make check-radicle-tests; echo "check-radicle-tests exit=$?"
radicle-smoke: ok
check-radicle-tests exit=0
```

## Test 8 — syntax (shellcheck skipped)

`shellcheck` is not installed on minius; not installed, skipped. (`check-shell` covers
`bin/*` only, not `tests/`.)

```
$ sh -n tests/radicle-smoke.sh; echo "sh -n exit=$?"
sh -n exit=0
```

## Definition of Done — `make -k check` on minius (from the worktree)

```
$ make -k check > check.log 2>&1; echo "make -k check exit=$?"
make -k check exit=2
$ grep -n 'Error\|\*\*\*' check.log
20:make: *** [check-shellcheck] Error 1
91:make: *** [check-radicle] Error 1
113:AttributeError: 'SourceFileLoader' object has no attribute 'load_module'. Did you mean '.exec_module' instead of '.load_module'?
114:make: *** [check-tmux-hygiene] Error 1
```

Failing targets, each with its first error line:

1. `check-shellcheck`: `ShellCheck missing; run make install-shellcheck or make apply`
2. `check-radicle`: `[--] LaunchAgent : deployed plist differs from a fresh render; fix: make setup-radicle`
   (worktree artifact, see Deviation 1; passes with the shared checkout's path)
3. `check-tmux-hygiene`: `AttributeError: 'SourceFileLoader' object has no attribute 'load_module'. ...`
   (from `tests/hygiene/session-task.py` line 21, Python 3.12.0)

`check-radicle-tests` passed inside the run (`radicle-smoke: ok`).

`check-radicle` evidence (read-only):

```
$ make check-radicle RADICLE_SERVICE_BIN=/Users/durant/dot_files/bin/radicle-node-service; echo "exit=$?"
==> Radicle
    [ok] rad         : rad 1.10.3 (unknown)
    [ok] git-remote-rad: /opt/homebrew/bin/git-remote-rad
    [ok] identity    : durant did:key:z6MkishZ3s2Hqf2Q9JKi5Gth9hSSeuzs7wXHVJMXiQHyVxss
    [ok] LaunchAgent : com.durantschoon.radicle-node running
    [ok] node        : running, 6 connected peer(s)
exit=0
$ make check-radicle >/dev/null 2>&1; echo "exit=$?"     # worktree CURDIR
exit=2
```

Read-only diff of the live plist against a hand render (`sed` of the template) with
`@RADICLE_SERVICE@` = worktree path vs shared-checkout path: the worktree render differs
only in the two `radicle-node-service` paths; the shared-checkout render is identical
(diff exit 0).

## git diff --stat (base..HEAD, before adding this report)

```
 tests/radicle-smoke.sh | 78 ++++++++++++++++++++++++++++++++++++++++++++++----
 1 file changed, 72 insertions(+), 6 deletions(-)
```

## Deviations

1. DoD says `check-radicle` passes under `make -k check`; from this worktree it fails.
   Cause: `RADICLE_SERVICE_BIN := $(CURDIR)/bin/radicle-node-service`, so a render in a
   worktree names the worktree's script while the deployed plist names
   `/Users/durant/dot_files/bin/...`. It is independent of this change (it reads only the
   real plist) and would fail identically at the base from any worktree. With
   `RADICLE_SERVICE_BIN` set to the shared checkout's path it passes (exit 0, above). I did
   not run `make` in the shared checkout (worktree rule) and did not edit the Makefile.
2. The PATH assertion sits after the stubs are written and `chmod +x`'d, not literally
   "right after `export PATH=`": before the files exist `command -v` would resolve the
   real commands and the assertion would always fail. It still runs before any `make`.
3. The `launchctl bootstrap` stub, on a path outside the scratch home, also appends
   `bootstrap-outside <path>` to `calls`, and the test's failure branch for the first
   `make setup-radicle` turns that into `fail "launchctl bootstrap of a plist outside the
   scratch home: <path>"`, so the message is the test's last line, not only the stub's
   stderr inside make output.
4. The second assertion's message changed from "check-radicle ran auth or restart" to
   "check-radicle ran auth or start" to match the new record.
5. The `pkill` check runs before part 7 (which truncates `calls`) rather than at the very
   end; part 7's own "calls stays empty" check covers the rest.
6. Test 4's copy reaches an outside path by overriding `RADICLE_PLIST_DST` on the first
   `make` line (plus `mkdir -p "$tmp/elsewhere"`) rather than editing the stub; the prompt
   allowed editing the copy, and this drives the real recipe into the stub's refusal.
   Copies lived in the session scratchpad, not `$tmp` of the test; not committed.
7. Test 1 not executed, by instruction; baseline cited from the stage 40 REPORT.
8. Product change and report are in one commit.

## Open questions

1. systemd stubs are untested: no systemd host. Also, because the `herd` stub is always on
   the scratch `PATH`, the Makefile's `$(shell command -v herd)` is true on every non-mac
   host, so the systemd branch is unreachable from this test as written; a Linux host
   without herd still runs hermetically, but through the herd branch. Exercising the
   systemd branch would need a variant run with the herd stub removed.
2. `RAD_HOME` is not unset by the test. It is unset on minius; if it were set in the
   environment, `RADICLE_HOME` and `bin/radicle-key-setup` would look at the real key
   directory (read-only checks; the stubs still record into the scratch home, so the test
   would fail rather than act). Consider `unset RAD_HOME` in a later stage.
3. `check-radicle` from a worktree always fails on mac (Deviation 1). Either reviewers run
   `make check` from the shared checkout, or the check could compare with something other
   than `$(CURDIR)`.
4. Other `make -k check` failures between 40a and a green check on minius:
   `check-shellcheck` (shellcheck not installed) and `check-tmux-hygiene`
   (`SourceFileLoader.load_module` missing under the `python3` on PATH, which reports 3.12.0; `tests/hygiene/session-task.py:21`).
5. The stage 40 prompt's "stage 41" (live-state migration of the job→task rename) still
   needs a new number.
