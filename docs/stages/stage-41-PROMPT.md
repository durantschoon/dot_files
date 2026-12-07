# Stage 41 — the Radicle smoke test stubs every service command, so `make check` on macOS never touches the live node

Host: mac (hostname `minius`; the defect only shows on macOS, where the Makefile's
`setup-radicle` takes the launchd branch). Branch `stage-41-radicle-smoke-stubs`, based
on `main` at the SHA named in the launch message. Merges back into `main`; the
coordinator merges and does NOT push (dot_files is public).

Needs: `sh -c 'echo ok'`, `make --version`, `launchctl print gui/$(id -u)/com.durantschoon.radicle-node >/dev/null && echo ok`
(the real node must be loaded, so that test 2 has something to measure). `shellcheck` is
optional (measured absent on minius 2026-12-07; `make check-shell` skips without it).

Numbering note: the stage 40 prompt says "stage 41" for the live-state migration of the
job→task rename. That migration is now "a later stage"; this stage took the number
because it unblocks 40a.

## Motivation (measured 2026-12-07 on minius at `5acf690`)

Stage 40a's executor ran the required baseline `make check` at `7d7ee10` and it exited 2:
`radicle-smoke: setup-radicle failed`, `make: *** [check-radicle-tests] Error 1`. The
same run took the user's Radicle node down (`launchctl bootout` of the live label at
13:15:22; the executor restored it by hand a minute later). The stage 40 REPORT on
`main` records the run. The last green `make check` in a report (stage 38, 2026-11-26)
was measured on orb-guix, where every Radicle target is a no-op; nothing shows
`make check` green on a Mac since `ad85257` (2026-11-20) made the smoke test exercise
the real `setup-radicle` with `RADICLE_SKIP=`.

Why, read from the code at `5acf690`:

- `tests/radicle-smoke.sh` part 4 (lines 42–101) puts stubs for `rad`, `herd`,
  `ssh-keygen`, `git-remote-rad` and `pgrep` on a scratch `PATH` and a scratch `HOME`,
  then runs `make setup-radicle RADICLE_SKIP=` and `make check-radicle`.
- On macOS the Makefile's `setup-radicle` (lines 2775–2789, the `ifeq ($(os),$(OS_MAC))`
  branch) does not call `herd`. It renders the plist into the scratch
  `$(HOME)/Library/LaunchAgents` (harmless), then runs the REAL `launchctl bootout
  gui/$(id -u)/com.durantschoon.radicle-node` (takes the live node down) and the REAL
  `launchctl bootstrap gui/$(id -u) <scratch plist>` (loads a KeepAlive agent whose
  program, `$tmp/bin/radicle-node`, does not exist). `check-radicle` (lines 2843–2852)
  then asks the real `launchctl print` for `state = running`, finds none, and fails.
- The herd stub records `restart` in `$RADICLE_SMOKE_HOME/calls`; the assertion on line 98
  expects exactly `auth` then `restart`, which the launchd branch can never produce.
  So the test is structurally Linux-only although it runs on every host.
- Part 5 (lines 103–112) can reach the recipe's `pkill -x radicle-node` (line 2784) when
  `pgrep` (stubbed, says "running" once the `running` marker exists) is true and the
  `rad node stop` stub returns 1 (its `*)` case). `pkill` is not stubbed. Today part 5
  fails earlier in `bin/radicle-key-setup`, so this path is latent, not measured firing.

## The change

Make the smoke test hermetic on every host the Makefile knows (`mac`, Guix/`herd`,
systemd), by stubbing every command the three `setup-radicle` branches and
`check-radicle` call, and by asserting the stubs are the ones that run.

1. **Stubs.** In `$tmp/bin`, add `launchctl`, `pkill` and `systemctl`, and extend `rad`
   and `herd`:
   - `launchctl bootout gui/<uid>/<label>`: exit 0, records nothing (the recipe ignores its
     status).
   - `launchctl bootstrap gui/<uid> <plist>`: FAILS the whole test (print the path, exit 1)
     unless `<plist>` is under `$RADICLE_SMOKE_HOME`; otherwise touches
     `$RADICLE_SMOKE_HOME/running` and appends `start` to `calls`. This is the safety
     assertion: a bootstrap of anything outside the scratch home is the defect itself.
   - `launchctl print gui/<uid>/<label>`: prints `state = running` when the `running`
     marker exists, else exits 1.
   - `herd restart radicle-node`: records `start` (was `restart`); the other `herd` cases
     stay as they are.
   - `rad node stop`: removes the `running` marker and records `stop`.
   - `pkill`: records `pkill` and exits 0. Any `pkill` in `calls` fails the test at the
     end (the recipes only reach it when stopping a hand-started node, which the test
     never simulates).
   - `systemctl --user daemon-reload` / `enable --now radicle-node` / `is-active --quiet
     radicle-node`: the same marker protocol (`enable --now` touches `running`, records
     `start`; `is-active` tests the marker). Unmeasured here (no systemd host); write
     it so a Linux host without `herd` also runs hermetically, and say in the report
     that it is untested.
   - Every stub keeps the one-line shape of the existing ones (POSIX `sh`, `case`).
2. **Expectations.** Line 98 and line 101 expect `auth` then `start`. Part 7 (orb-guix
   skip) is unchanged.
3. **Prove the stubs are live before any `make`.** Right after `export PATH=...`, for each
   of `rad herd launchctl pgrep pkill systemctl ssh-keygen git-remote-rad`, fail with
   `fail "stub not first on PATH: <name> -> <path>"` unless `command -v <name>` resolves
   under `$tmp/bin`. Note the Makefile prepends `$(HOME)/.local/bin:$(HOME)/.radicle/bin`
   for `setup-radicle`/`check-radicle` (line 2752); with `HOME` scratch these do not exist,
   so the stubs stay first. Say so in a comment.
4. **Header comment.** Update lines 42–43 to say what is stubbed and why the stubs are
   asserted (the 2026-12-07 incident, one sentence, no names of machines other than
   `minius`).

Do not change the Makefile. Its mac branch is correct for real use; the test was the
defect. If the fix turns out to need a Makefile change, that is the Blocked protocol.

## Ground rules

- **Never touch the live node.** The only `launchctl` you run against the real label is
  the read-only `launchctl print gui/$(id -u)/com.durantschoon.radicle-node` for test 2.
  Never `bootout`, `bootstrap`, `kickstart`, `rad node stop/start`, `pkill` or `kill` on
  anything you did not create. If a run of yours takes the node down anyway, restore it
  (`launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.durantschoon.radicle-node.plist`)
  and report it as a deviation with the timestamps, as stage 40's executor did.
- Run the smoke test only through `sh tests/radicle-smoke.sh` and `make check-radicle-tests`
  (and `make -k check` for the DoD). Never `make` with no goal.
- Do not edit `claude/`, `private/`, `remindme/`, `docs/stages/` other than the report,
  `Makefile`, or anything under `~/Repos/ds/central-command`.
- No `--no-verify`. Commits are signed; never bypass signing.

## Allowed files

- `tests/radicle-smoke.sh`
- `docs/stages/stage-41-REPORT.md`

## Enumerated tests

1. At the base (before any edit): `sh tests/radicle-smoke.sh` on minius; record the exit
   status and the last stderr line. Expected: exit 1, `radicle-smoke: setup-radicle failed`.
   **Do this ONLY after reading test 2's note:** running the base test restarts the live
   node (that is the defect). So: skip the base run of the broken test. Record instead
   the stage 40 REPORT's measurement as the baseline, and cite it.
2. Live node untouched: before the first and after the last run of the fixed test, record
   `launchctl print gui/$(id -u)/com.durantschoon.radicle-node | grep -E 'state =|pid ='`
   and `pgrep -x radicle-node`. The state is `running` both times and the pid is the same.
3. `sh tests/radicle-smoke.sh` exits 0 on minius and prints `radicle-smoke: ok`.
4. The safety assertion fires: with a copy of the test whose `launchctl` stub is given a
   plist path outside the scratch home (edit the copy only, in `$tmp`), the test fails with
   the bootstrap-path message. Record the run; the copy is not committed.
5. The PATH assertion fires: a copy that leaves `pkill` out of `$tmp/bin` fails with
   `stub not first on PATH: pkill`. Record the run.
6. `calls` after part 4 is exactly `auth` then `start` and never contains `pkill`
   (asserted in the test; quote the assertion lines).
7. `make check-radicle-tests` exits 0.
8. If `shellcheck` is installed: `shellcheck tests/radicle-smoke.sh` has 0 error- or
   warning-level findings (`check-shell` covers `bin/*` only; say so). If it is not
   installed, record `sh -n tests/radicle-smoke.sh` exit 0 and say shellcheck was skipped;
   do not install it.

## Definition of Done

- Tests 2–8 pass, test 1 is recorded as described.
- `make -k check` on minius: record the exit status and every target that fails. The
  radicle targets (`check-radicle-tests`, `check-radicle`) pass. Any OTHER failing target
  is not yours to fix: list it with its first error line under Open questions, so the
  coordinator knows what else stands between 40a and a green `make check` on this host.
- Commit message, exactly:
  `fix(radicle): the smoke test stubs launchctl, pkill and systemctl, so make check on macOS leaves the live node alone`

## Report (`docs/stages/stage-41-REPORT.md`)

Exact commands and output, versions, the test-2 before/after lines, the `make -k check`
target list, every deviation numbered, open questions (including the untested systemd
stubs), and one line naming the commit so the stage 40a relaunch can cite it.

## Blocked protocol

If the fix needs the Makefile, if the live node changes state during your work, or if a
case is unclear: stop, write the report with `Status: BLOCKED`, what you tried and what
you need. Commit only the report.
