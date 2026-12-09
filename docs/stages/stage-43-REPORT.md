# Stage 43 REPORT — idle or working for every agent engine: the signals and the probe

Status: DONE, with one pre-existing gate failure: `make check-tasks-tests` exits 2
at the base and at the end, the same two `hibernate-smoke` assertions both times,
in a case this stage does not touch (Deviation 1).

- Host: minius (`hostname` → `minius`). Worktree
  `/Users/durant/dot_files/.claude/worktrees/stage-43-agent-state-signals`, branch
  `stage-43-agent-state-signals`, launch/base SHA
  `0cae0365e25ceb438592b92b700800d3919df29e` (`git merge-base --is-ancestor` ok, tree
  clean before the first edit, `core.hooksPath githooks` set).
- This report is in the same commit as the change. Not pushed (the coordinator merges).
- Every probe output below is from an `--anon` run. The name-to-label mapping is in
  a scratch file outside every repository and is not committed.

## Needs probes

```
$ tmux -V
tmux 3.8
$ zsh --version
zsh 5.9 (arm64-apple-darwin26.0)
$ python3 --version
Python 3.12.0
$ herdr --version
herdr 0.9.1
$ for c in codex agy grok; do command -v $c; done
/opt/homebrew/bin/codex
/Users/durant/.local/bin/agy
/Users/durant/.local/bin/grok
$ ls ~/.claude/local/claude
/Users/durant/.claude/local/claude
```

All exited 0.

Versions: Claude Code 2.1.284 (`~/.claude/local/claude --version`), agy 1.5.27,
grok 1.0.104 (c886b8920efa), Herdr 0.9.1, tmux 3.8. `codex --version` fails:
`dyld: Library not loaded: /opt/homebrew/opt/llhttp/lib/libllhttp.9.4.dylib`
(open question 1); the one live codex session predates that.

## Checklist

- [x] `docs/AGENT-STATE-SIGNALS.md`: all four engines; per engine the hook events,
      their input and environment, `$TMUX` in the hook, where it is configured and
      whether that needs an edit this stage may not make, the kind of idle prompt,
      an outside "are you busy"; every claim with its command, file and line, or URL
      and fetch date; the fallback rule and why a redraw counts as working; the
      measurement summary.
- [x] `bin/agent-state-probe` (Python, like `bin/mr-agents`): one line per session
      (`--json`: one object per line, same fields); engine from
      `@agent-task-engine`, falling back to the older option; `window_activity` age
      and whether it moved in the window; whole-tree CPU and agent-process CPU over
      `--window N` (default 10); Herdr's state matched through
      `herdr pane process-info` (`no-match` otherwise); `verdict()` a pure function
      with `CPU_BUSY_FRACTION` and `IDLE_AFTER_SECONDS` named at the top;
      `--anon`/`--anon-map`; `--tmux CMD`, `--herdr CMD|none`; refuses under the
      harness variable without both; leaves out the session it runs inside.
- [x] `tests/agent-state/smoke.zsh` (+ `fake-agent`, `herdr-stub`): tests 1-9, 41
      assertions, all pass; each seen failing before the change (below).
- [x] `Makefile`: `check-agent-state-tests`, not a prerequisite of `check`, help line.
- [x] `tests/tasks/no-job-word.allow`: two lines, both for the `@agent-job-engine`
      fallback, each with its reason.
- [x] Measurement: 36 runs over 33.5 minutes, own session excluded every run.
- [x] Read-only on live state: only `tmux list-sessions`/`list-panes` with `-F`,
      `ps` (including `ps -E` checked for the presence of two variable names only),
      `herdr agent list`, `herdr integration status`, `herdr pane process-info`,
      reading installed hook/config files, and modification times. No
      `capture-pane`, `send-keys`, `attach`, `pipe-pane`, `herdr pane read` or
      `send-text`; no transcript content; no agent started or stopped; no hook or
      setting edited; no `launchctl` by me (see Deviation 2 for the existing suite).

## Gates: baseline (at `0cae036`, before any edit) and final

| Gate | Baseline | Final |
|---|---|---|
| `make check` | exit 0 | exit 0 |
| `make check-shell` | exit 0, 0 errors, 22 warnings | exit 0, 0 errors, 22 warnings |
| `make check-agent-state-tests` | no such target | exit 0, 41/41 |
| `make check-tasks-tests` | **exit 2**: hibernate-smoke 43/45 | **exit 2**: hibernate-smoke 43/45 (same two) |
| `tests/tasks/no-job-word.zsh` | ok (108 allowlist lines) | ok (110 allowlist lines) |
| `python3 -m py_compile bin/agent-state-probe` | (no file) | exit 0 |

`check-shell` only checks sh/bash/dash shebangs; the probe is Python
(`#!/usr/bin/env python3`), so it is skipped there (`grep -c agent-state-probe` on
its output: 0) and `py_compile` is its check instead. `make -n check` contains no
`check-agent-state-tests` step.

Baseline `make check` (tail):

```
==> check-shell: 0 error-level findings (22 warning(s) reported, not fatal)
==> all checks passed
make check  6.23s user 5.32s system 60% cpu 19.074 total
```

Baseline `make check-tasks-tests` (summary lines; temp paths elided):

```
# 48 assertions passed, 0 skipped, 48 total
# 48 assertions passed, 0 skipped, 48 total
compat-smoke: 146/146 passed
no-job-word: ok (108 allowlist lines)
# 466 assertions passed, 0 skipped, 466 total
claude-smoke: 364/364 passed, 17 skipped, 381 total
  FAIL the other checkout's twin is started
  FAIL … and reported back
       no [tw2-twin is back] in: agent-relaunch: repo-a1 is already up -- leaving it alone
hibernate-smoke: 43/45 passed
make: *** [check-tasks-tests] Error 1
make check-tasks-tests  33.91s user 54.70s system 17% cpu 8:37.85 total
```

`./tests/tasks/hibernate-smoke.zsh` run alone afterwards: the same two FAILs,
`hibernate-smoke: 43/45 passed`, exit 1. Deterministic, not load.

Final `make check`:

```
==> check-shell: 0 error-level findings (22 warning(s) reported, not fatal)
==> all checks passed
```

Final `make check-tasks-tests` (summary lines):

```
# 48 assertions passed, 0 skipped, 48 total
# 48 assertions passed, 0 skipped, 48 total
compat-smoke: 146/146 passed
no-job-word: ok (110 allowlist lines)
# 466 assertions passed, 0 skipped, 466 total
claude-smoke: 364/364 passed, 17 skipped, 381 total
  FAIL the other checkout's twin is started
  FAIL … and reported back
hibernate-smoke: 43/45 passed
make: *** [check-tasks-tests] Error 1
make check-tasks-tests  32.51s user 52.01s system 16% cpu 8:44.37 total
```

Final `make check-agent-state-tests` (run 3 more times by hand at the final
thresholds: 41/41 each time):

```
agent-state-probe smoke (private tmux in <tmp>)
  ok   the probe exists and is executable
  ok   text run exits 0
  ok   --json run exits 0
  ok   1  a fake working agent (CPU + spinner) is working
  ok   1  a fake idle agent (sleeping, static pane) is idle
  ok   1  ... and its pane did not change
  ok   2  CPU burn with a static pane is working
  ok   2  ... its pane did not change
  ok   2  ... and the reason is the tree's CPU
  ok   3  a redraw loop's pane changed
  ok   3  ... the reason names the pane output
  ok   3  ... and not the tree's CPU (it burns almost none)
  ok   3  ... and the verdict follows the rule: working
  ok   4  a session with no engine option is unknown
  ok   4  ... its engine is shown as -
  ok      @agent-job-engine alone is read as the engine
  ok      @agent-task-engine wins when set
  ok      herdr state matched through the attach target
  ok      herdr working makes an otherwise idle session working
  ok      a session no Herdr pane attaches is no-match
  ok   6  --window 2 takes at least 2 s (took 2.3671739101s)
  ok   6  ... and at most 2 s plus 3 s overhead (took 2.3671739101s)
  ok   5  --json parses one object per line, same fields as text, same sessions
  ok      --anon exits 0
  ok      --anon prints no session name
  ok      --anon labels sessions <engine>-N
  ok      --anon-map keeps the mapping in the scratch file
  ok      --anon-map inside the repository is refused
  ok      ... and nothing was written there
  ok   7  no capture-pane/send-keys/pipe-pane literal in the probe
  ok   7  the probe has tmux calls to inspect
  ok   7  every tmux call in the source is list-sessions/list-panes/display-message
  ok   7  the logging tmux stub saw calls
  ok   7  ... only list-sessions, list-panes, display-message
  ok   7  the herdr stub saw calls
  ok   7  herdr was asked only agent list and pane process-info
  ok   9  no --tmux and no --herdr: refused (64)
  ok   9  ... saying why
  ok   9  --tmux without --herdr: refused
  ok   9  --herdr without --tmux: refused
  ok   8  checksums of ~/.claude/settings.json, ~/.codex names, herdr config.toml unchanged

agent-state smoke: all 41 passed
```

### Seen failing before the change

1. No probe (`AGENT_STATE_PROBE=/nonexistent/agent-state-probe`): 33 of 39 FAILED
   (the suite then had 39 assertions; the two "stub saw calls" guards came after).
   Passing vacuously: "not the tree's CPU" (3), "at most 2 s plus overhead" (6),
   "--anon prints no session name", "nothing was written there", "herdr was asked
   only ..." (7), and test 8. That run is also what exposed test 6's own bug
   (`EPOCHREALTIME` needs `zmodload zsh/datetime` under `zsh -f`).
2. A mutant probe that also calls `tmux capture-pane -p` (on the private server):
   3 FAILED, all test 7 (the literal grep, the source grep, the logging stub).
3. A mutant whose harness refusal exits 0 instead of 64 (it still reads nothing):
   3 FAILED, all test 9.
4. Test 8 cannot be shown failing without changing live config, which this stage
   may not do (Deviation 4).

## `git diff 0cae0365e25ceb438592b92b700800d3919df29e --stat`

```
 Makefile                       |   8 +
 bin/agent-state-probe          | 471 +++++++++++++++++++++++++++++++++++++++++
 docs/AGENT-STATE-SIGNALS.md    | 243 +++++++++++++++++++++
 docs/stages/stage-43-REPORT.md | 456 +++++++++++++++++++++++++++++++++++++++
 tests/agent-state/fake-agent   |  33 +++
 tests/agent-state/herdr-stub   |  41 ++++
 tests/agent-state/smoke.zsh    | 206 ++++++++++++++++++
 tests/tasks/no-job-word.allow  |   2 +
 8 files changed, 1460 insertions(+)
```

## The measurement

### What ran

`/tmp/s43/measure.py` (scratch, not committed): 36 times, `agent-state-probe --json
--window 10`, then 30-60 s of random sleep; after each probe, the ground-truth
modification times below. 36 runs, first start to last end 33.5 minutes, gaps
between run starts 42-70 s. Every run listed 14 sessions (11 claude, 1 codex, 1
agy, 1 with no engine option) and left out 1 (the session this measurement ran
inside: its pane's process is an ancestor of the probe), so 36 of 36 runs printed
`left out 1 session(s) this probe runs inside`. The engine-less session is
`unknown` in every run and is not counted below.

A final `--anon` run, as published:

```
$ bin/agent-state-probe --anon --anon-map <scratch file> --window 10
agent-state-probe: left out 1 session(s) this probe runs inside (--include-self keeps them)
session=unknown-1 engine=- attached=0 activity_age_s=29306 activity_changed=no tree_cpu_s=0.07 agent_cpu_s=- window_s=10.21 procs=1 herdr=no-match verdict=unknown reason='no engine option on the session'
session=agy-1 engine=agy attached=1 activity_age_s=1 activity_changed=yes tree_cpu_s=0.00 agent_cpu_s=0.00 window_s=10.21 procs=2 herdr=idle verdict=working reason='pane output 1s ago < 120s'
session=claude-1 engine=claude attached=1 activity_age_s=1017 activity_changed=no tree_cpu_s=0.21 agent_cpu_s=0.21 window_s=10.21 procs=2 herdr=idle verdict=working reason='tree cpu 0.021 of a core >= 0.020'
session=claude-2 engine=claude attached=1 activity_age_s=897 activity_changed=no tree_cpu_s=0.09 agent_cpu_s=0.09 window_s=10.21 procs=2 herdr=idle verdict=idle reason='tree cpu 0.009 of a core < 0.020; no pane output for 897s; herdr idle'
session=claude-3 engine=claude attached=1 activity_age_s=1142 activity_changed=no tree_cpu_s=0.43 agent_cpu_s=0.43 window_s=10.21 procs=2 herdr=idle verdict=working reason='tree cpu 0.042 of a core >= 0.020'
session=claude-4 engine=claude attached=0 activity_age_s=29309 activity_changed=no tree_cpu_s=0.06 agent_cpu_s=0.06 window_s=10.21 procs=1 herdr=no-match verdict=idle reason='tree cpu 0.006 of a core < 0.020; no pane output for 29309s'
session=claude-5 engine=claude attached=0 activity_age_s=29308 activity_changed=no tree_cpu_s=0.05 agent_cpu_s=0.05 window_s=10.21 procs=1 herdr=no-match verdict=idle reason='tree cpu 0.005 of a core < 0.020; no pane output for 29308s'
session=claude-6 engine=claude attached=0 activity_age_s=29307 activity_changed=no tree_cpu_s=0.04 agent_cpu_s=0.04 window_s=10.21 procs=1 herdr=no-match verdict=idle reason='tree cpu 0.004 of a core < 0.020; no pane output for 29307s'
session=claude-7 engine=claude attached=0 activity_age_s=29308 activity_changed=no tree_cpu_s=0.07 agent_cpu_s=0.07 window_s=10.21 procs=1 herdr=no-match verdict=idle reason='tree cpu 0.007 of a core < 0.020; no pane output for 29308s'
session=claude-8 engine=claude attached=0 activity_age_s=29307 activity_changed=no tree_cpu_s=0.06 agent_cpu_s=0.06 window_s=10.21 procs=1 herdr=no-match verdict=idle reason='tree cpu 0.006 of a core < 0.020; no pane output for 29307s'
session=claude-9 engine=claude attached=0 activity_age_s=29308 activity_changed=no tree_cpu_s=0.05 agent_cpu_s=0.05 window_s=10.21 procs=1 herdr=no-match verdict=idle reason='tree cpu 0.005 of a core < 0.020; no pane output for 29308s'
session=claude-10 engine=claude attached=1 activity_age_s=920 activity_changed=no tree_cpu_s=0.07 agent_cpu_s=0.07 window_s=10.21 procs=2 herdr=idle verdict=idle reason='tree cpu 0.007 of a core < 0.020; no pane output for 920s; herdr idle'
session=claude-11 engine=claude attached=0 activity_age_s=29308 activity_changed=no tree_cpu_s=0.05 agent_cpu_s=0.05 window_s=10.21 procs=1 herdr=no-match verdict=idle reason='tree cpu 0.005 of a core < 0.020; no pane output for 29308s'
session=codex-1 engine=codex attached=1 activity_age_s=89 activity_changed=no tree_cpu_s=0.04 agent_cpu_s=0.04 window_s=10.21 procs=3 herdr=idle verdict=working reason='pane output 89s ago < 120s'
```

### Ground truth, and how weak it is

"Working" in an observation = any of these during that probe window:

- **claude**: the newest `*.jsonl` in the Claude projects directory for the
  pane's working directory was modified (only its mtime; no two live Claude
  sessions shared a directory, 0 ambiguous observations); or
  `~/.claude/sessions/<agent pid>.json` was modified (mtime only).
- **codex**: the newest file under `~/.codex/sessions/` was modified.
- **agy**: the newest file under `~/.gemini/antigravity-cli/` was modified.
- **Herdr**: `agent_status` `working` or `blocked` for a Herdr pane attaching the
  session.

"Idle" = none of these, with at least one source available.

How weak: a transcript mtime is blind in exactly the dangerous direction (a long
tool call writes nothing, so a working agent reads as idle); codex's directory
never moved in 36 windows, so it cannot confirm anything; agy's directory holds
logs and databases as well as conversations, so a hit may not be a turn; and
Herdr, intended as the strong source, said `idle` in every one of its 216
matched observations, including all 19 where an mtime said working. So the
"idle" label is weak everywhere, and Herdr `idle` is no evidence at all for a
session attached through tmux. (Herdr's state is screen detection, per the
header of its agy hook; its claude, codex and agy hooks report only
`SessionStart`.)

### Table per engine (thresholds as shipped: tree CPU >= 0.02 of a core, pane output < 120 s)

| | claude | codex | agy | grok |
|---|---|---|---|---|
| sessions / observations | 11 / 396 | 1 / 36 | 1 / 36 | 0 / 0 |
| working / idle (ground truth) | 18 / 378 | 0 / 36 | 1 / 35 | unmeasurable |
| working obs by source | transcript 18, session file 5, Herdr 0 | none | agy dir 1, Herdr 0 | - |
| Herdr matched / said working | 144 / 0 | 36 / 0 | 36 / 0 | - |
| tmux activity moved while working | 17 of 18 | n/a | 1 of 1 | - |
| tmux activity still while idle | 366 of 378 | 33 of 36 | 0 of 35 | - |
| ... idle & detached: moved | 0 of 252 | - | - | - |
| ... idle & attached: moved | 12 of 126 | 3 of 36 | 35 of 35 | - |
| tree CPU, idle (core fraction) | min 0.002, median 0.008, p95 0.023, max 0.151 | median 0.004, max 0.007 | median 0.001, max 0.013 | - |
| tree CPU, working | min 0.014, then 0.040; median 0.078; max 0.328 | - | 0.003 | - |
| Herdr agrees with tmux activity / tree CPU / both | 92 / 106 / 87 of 144 | 18 / 36 / 18 of 36 | 0 / 36 / 0 of 36 | - |
| **false idle**, tmux activity (age < 120 s or moved) | 0 of 18: insufficient data | 0 of 0: insufficient data | 0 of 1: insufficient data | unmeasurable |
| **false idle**, activity moved in window only | 1 of 18: insufficient data | insufficient data | 0 of 1: insufficient data | unmeasurable |
| **false idle**, tree CPU >= 0.02 | 1 of 18: insufficient data | insufficient data | 1 of 1: insufficient data | unmeasurable |
| **false idle**, agent-process CPU >= 0.02 | 1 of 18: insufficient data | insufficient data | 1 of 1: insufficient data | unmeasurable |
| **false idle**, Herdr | 18 of 18: insufficient data | insufficient data | 1 of 1: insufficient data | unmeasurable |
| **false idle**, combined (the shipped rule) | 0 of 18: insufficient data | insufficient data | 0 of 1: insufficient data | unmeasurable |
| false working, combined | 39 of 378 | 18 of 36 | 35 of 35 | - |
| verdict, shipped rule | idle 339, working 57 | idle 18, working 18 | working 36 | - |

Answers, per the prompt's questions:

- **Does tmux last-activity change while working and stay still while idle?**
  Claude: yes, 17 of 18 and 366 of 378; every one of the 12 exceptions was an
  attached session (0 of 252 detached), which fits the prompt's suspicion that
  something periodic bumps attached sessions (or those were real work no mtime
  saw). Codex: still in 33 of 36 idle windows, but its last output was under
  120 s old in 18 of 36, so it prints every few minutes while idle. agy: no; it
  moved in 35 of 35 idle windows.
- **Does tree CPU separate working from idle, and at what threshold?** For
  Claude, mostly: idle p95 0.023, working all but one at 0.040 or more. The
  shipped threshold 0.02 sits under the working cluster at the cost of 21 of 378
  idle windows read as working; 0.03 would cost 13 and miss nothing more in this
  data. One working observation used 0.014 of a core and had printed 97 s
  earlier: a quiet stretch, caught only by the 120 s activity window. Codex and
  agy stayed under 0.013 of a core throughout, with almost no working
  observations to compare. The agent process alone gave the same answer as the
  whole tree in every observation (no MCP helper burned enough to matter; trees
  had 1-8 processes).
- **Where Herdr reports a state, how often does it agree?** It never reported
  anything but `idle` (216 of 216). Agreement with tmux activity 110 of 216,
  with tree CPU 178 of 216, with both 105 of 216; the disagreements are the
  other signals seeing work or redraws that Herdr did not.
- **False idle.** The combined rule had none: 0 of 18 Claude working
  observations, 0 of 1 agy. Each single signal missed at least one, Herdr all 19.
  All of these rest on fewer than 20 working observations, so by this stage's
  rule every rate is **insufficient data**; codex has 0 working observations
  (insufficient data) and grok is **unmeasurable**.

## Deviations

1. **`make check-tasks-tests` fails at the base and at the end** (exit 2,
   `hibernate-smoke: 43/45 passed`, "the other checkout's twin is started" and
   "… and reported back", in the "agent-relaunch from another checkout that uses
   the same task name" case). It reproduced alone, so it is not load. The
   executor contract calls a gate that fails on the base a Blocked finding; the
   prompt's Definition of Done instead says to record a pre-existing failure as a
   finding, and the fix (`.agent-tasks.zsh` or `tests/tasks/hibernate-smoke.zsh`)
   is outside this stage's allow-list. I followed the prompt, recorded it, and
   finished; this stage changes nothing that suite exercises, and every other
   suite in the target passes at the base and at the end. The coordinator may
   prefer to treat it as a block.
2. **`make check-tasks-tests` runs `launchctl` internally** (claude-smoke and
   smoke bootstrap and boot out their own `local.task.claudesmoke.*` /
   `local.task.tasksmoke.*` test labels, and boot out stale ones under those
   prefixes). The ground rules forbid `launchctl`; the Definition of Done requires
   this target. I ran the target unchanged, twice (baseline, final), and ran no
   `launchctl` myself.
3. **The probe also calls `herdr pane process-info`**, which the "it reads only"
   sentence of part 2 does not list but the same part prescribes for matching
   panes to sessions, and the launch message allows.
4. **Test 8 passes vacuously before the change**, and so do five other guard
   assertions (listed under "Seen failing"). Showing test 8 failing would mean
   changing live config, which this stage forbids.
5. **Herdr reports argv[0] `codex` / `agy`, process name `tmux`**, for the attach
   clients of the codex and agy Herdr panes; the first version of the probe
   matched on argv[0] and missed them. It now accepts either; the stub reproduces
   the shape.
6. **Thresholds changed after the measurement**: the probe ran with
   `CPU_BUSY_FRACTION = 0.10` during the 36 runs (a guess); the measured data were
   re-scored at 0.02 and that is what ships. The fields the runs recorded do not
   depend on the threshold, so the table above is the shipped rule applied to the
   raw numbers. The Herdr name match (Deviation 5) landed before run 0; the
   anon-map check (Deviation 7) and the threshold change landed while the runs
   went on, and neither changes a field the table uses (the recorded `verdict`
   and `reason` at 0.10 are not used).
7. **`--anon-map` refuses any path inside a git work tree** (any ancestor with a
   `.git`), not only this repository: a mutant test run from `/tmp` wrote fixture
   names into the worktree before that change (removed; it held only fixture
   session names).
8. **`ps -E`** (macOS: show a process's environment) was used once, on the live
   agent processes, to count which carry `TMUX` and `HERDR_PANE_ID`; only those two
   booleans were extracted, no value was printed or stored.
9. **Engine binaries were run only with `--version`**; the hook questions were
   answered from installed files and vendor docs.
10. **The engine-less session** (a live Claude process whose session has neither
    engine option) is `unknown` in all 36 runs, as test 4 requires, and is left
    out of the table.
11. **`docs/AGENT-STATE-SIGNALS.md` describes the idle prompts of claude and codex
    from general knowledge**, marked unverified: capturing a pane to check is
    forbidden here.

## Open questions

1. `codex --version` fails to load `libllhttp.9.4.dylib` from Homebrew: a new codex
   session may not start on minius until `brew` repairs it. Not investigated
   (outside scope).
2. The `hibernate-smoke` twin-relaunch failure (Deviation 1) needs its own stage.
3. Herdr says `idle` for every tmux-attached agent, even working ones. Is its
   screen detection failing inside a `tmux attach` pane, or is state for those
   panes simply not tracked? `herdr agent explain` might say, but it may print
   pane content, so it was not run.
4. `~/.claude/sessions/<pid>.json` may carry a state field; reading its contents
   was not granted. If it does, it is a no-hook Claude signal better than any here.
5. Which hook would be the dot_files-owned place for Claude: `--settings FILE` on
   the launcher (no edit to `~/.claude/settings.json`), or a plugin? And grok reads
   Claude's settings hooks too, so whichever adapter lands must check
   `GROK_HOOK_EVENT` before writing as Claude.
6. Codex's `notify` slot is taken by the Computer Use client; codex lifecycle hooks
   in `~/.codex/hooks.json` are the route, which means editing that file (needs a
   grant).

## Recommendation for stage 44

**The contract.** One file per agent session, written atomically
(write-temp-then-rename) by whatever knows the state, read only by
`task-hibernate --wait`:

```
${XDG_STATE_HOME:-~/.local/state}/agent-tasks/state/<tmux session name>.json
{"v": 1, "engine": "claude", "state": "working" | "idle" | "blocked",
 "since": <unix seconds>, "turn": "<engine's turn/prompt id or null>",
 "pid": <agent pid>, "source": "hook:claude" | "probe"}
```

Keyed by tmux session name: every live agent process carries `TMUX` (14 of 14
measured), Claude documents that hooks inherit its environment, and a child
process inherits it by default (unverified for codex, agy and grok until a hook
runs), so a hook can find its session with one
`tmux display-message -p -t "$TMUX_PANE" '#{session_name}'`. `--wait` treats a
session as idle only if its file says `idle`, the file's `pid` is still the agent
and, as a belt-and-braces check, the probe does not see CPU or fresh output; a
missing or stale file falls back to `agent-state-probe`.

**Which engines can write it through a hook:**

- **claude**: `UserPromptSubmit` → working; `Stop`, `StopFailure`, `Notification`
  `idle_prompt` → idle; `PermissionRequest` → blocked; `SessionEnd` → delete. Skip
  events with `agent_id` (subagents). Install via `--settings FILE` on the
  launcher or a plugin, not by editing `~/.claude/settings.json`.
- **codex**: `UserPromptSubmit` → working; `Stop`, `Interrupt` → idle;
  `PermissionRequest` → blocked; `SessionEnd` → delete; needs a line in
  `~/.codex/hooks.json` (an edit, so a grant).
- **agy**: first `PreInvocation` → working; `Stop` → idle; needs
  `~/.gemini/config/hooks.json` (an edit) or a workspace `.agents/hooks.json`. Its
  fallback is useless (the pane redraws), so the hook is the only way `--wait`
  ever finishes for agy.
- **grok**: the documented five-registration indicator (`UserPromptSubmit`;
  `Stop`, `StopFailure`, `StopCancelled`, `Notification idle_prompt`, keyed on
  `promptId`, skipping `subagentType`) in a new `~/.grok/hooks/agent-state.json`.
  Unmeasured: no live session.

**Which need the fallback:** any session started before the hooks exist, and
any engine whose hook did not fire (no file). The fallback is usable for Claude,
too eager for codex (idle reads working half the time) and never idle for agy.

**What stage 44 should build:** a single small `bin/agent-state-write ENGINE
EVENT` that reads the hook's stdin, maps the event to the state above, finds the
tmux session from `$TMUX_PANE`, and writes the file; the per-engine hook
registrations (Claude through `--settings` in the launcher; codex/agy/grok as
granted edits or new files, each with Durant's go-ahead); and `task-hibernate
--wait` reading the files with `agent-state-probe` as the fallback and a timeout.
Then re-run this stage's measurement with the hooks as ground truth: that is the
first time a false-idle rate here can rest on 20 or more working observations.
