# Stage pipeline envelope

Delegated implementation stages for this repo, run by `stage-executor` agents under
coordinator review. One global number sequence; each stage is a pair of files here:

- `stage-NN-PROMPT.md` — authored by the coordinator, committed to `main` BEFORE the
  executor launches. The committed text is canonical; the number is reserved by the
  commit.
- `stage-NN-REPORT.md` — written by the executor in its worktree, merged after review.

## Status (2026-11-09): paused at stage 16

The EWM + job-runner sequence (stages 01–16) is complete: every stage is a merged
PROMPT+REPORT pair, the gates were green at each merge (stage 16: smoke 402,
`make check`, `make check-jobs` all exit 0), and no stage branch or worktree
remains. The close-out retro below (reports 15–16) finishes the retro cadence —
the stage 15 retro covered 10–14, so 15–16 were the only un-retro'd tail, and
there is no owed stage 20 retro because the sequence stops here.

This is a pause, not a teardown. The [module extraction plan](../MODULE_EXTRACTION_PLAN.md)
is the next sequence and **continues this global numbering from stage 17**. The
job-runner robustness questions left open by reports 14–16 were migrated into that
plan's M1 backlog (its 2026-11-09 amendment) rather than kept as a separate list,
because several overlap the R1–R6 findings M1 already owns. Three remaining items
are follow-ups that are not stages: the `tests/jobs/lib.zsh` consolidation (an
executor stage — stage 17 if the pipeline resumes), the Claude-side `/recap` skill
(it lives in the `claude` submodule, out of a stage's reach), and the stale macOS
Login Items (`stage15probe-t1` plus ten old `job-tee` rows; needs admin —
`sfltool resetbtm` or the Settings pane).

## Discovered gates

This is a dotfiles repo: there is no test suite and no CI. What exists:

- `make check` — config-integrity checks (`check-home-sync` + `check-system`:
  host-name pairing, keyd sync, channel pins, secrets). Every stage runs this; it must
  pass. Never edit the checks themselves to make them pass.
- No static-check or e2e gate exists repo-wide. **Each stage prompt must therefore
  define its own Definition-of-Done gate** (e.g. an artifact existing, a command
  exiting 0), stated as exact commands.

## Guardrails (STOP-AND-ASK form)

Unifying principle: information, once obtained, is never silently discarded or
degraded.

1. **No live-profile mutations.** `guix home reconfigure`, `guix system reconfigure`,
   `guix pull`, `guix gc`, `herd` start/stop/restart, and package installs into any
   profile are coordinator/user actions. An executor needing one ⇒ STOP (Blocked
   protocol). Ephemeral `guix shell` environments are fine.
2. **Machine state outside the worktree is opt-in.** An executor touches paths outside
   its worktree only when the prompt grants them explicitly, and then creation-only or
   idempotent — never deleting or overwriting state it did not create. An ungranted
   need ⇒ STOP.
3. **Measured facts over guesses.** Plan documents in this repo record what was
   observed, with the command and output that observed it. When correcting a guess,
   keep a trace of what the guess was and what measurement replaced it. A correction
   you cannot cite evidence for ⇒ STOP.
4. **History is append-only.** Reports and plan history are corrected by new text, not
   by rewriting what a previous stage recorded. Rewriting a merged REPORT ⇒ STOP.
5. **Secrets stay out.** Nothing from `~/.ssh`, `~/.gnupg`, or `system/` secrets
   machinery is read into reports. A stage that seems to need one ⇒ STOP.

## Coordinator practices

- Stage prompts land on `main` before launch (canonical text + number reservation).
- At most one in-flight stage touches any shared file (docs/EWM_TRIAL_PLAN.md counts).
- Executors attempt their own push and expect credential failure; the coordinator
  pushes and merges.
- Review = whitelist audit + full diff read + independent gate rerun in the
  executor's worktree, never report-reading alone.
- Long builds: Bash calls cap at 10 minutes, so executors run builds with
  `run_in_background` and poll.
- Every prompt's Blocked protocol specifies a DISTINCT blocked-case commit message —
  reusing the success message makes the git log assert work that never happened
  (learned in stage 01).
- The coordinator runs `make check` before committing anything to `main`, prompts
  included — stage 01 blocked on a gate failure the coordinator had shipped
  (`bef8534`) and never noticed.
- Executor shells have a broken bare `grep` (Claude Code shell-snapshot artifact);
  prompts point executors at `git grep`/`rg` instead.
- Retro every 5 stages (before authoring stage NN where NN % 5 == 0): re-read the
  last five REPORTs' Deviations and Open-questions sections, fix systemic patterns in
  this README in the same commit as the new prompt.

### Added at the stage 05 retro (reports 01–04)

- **Out-of-worktree grants name what the code will actually produce.** Stage 03's
  grant said `~/src/ewm` and the executor had to create `~/src` too; stage 04's grant
  spelled artefacts `jobsmoke-<pid>` while the slug rule in the code produces
  `job-smoke-<pid>`, and granted a real `~/Library/LaunchAgents` write the test never
  needed. Derive grant names from the contract in the code (cite the function), and
  list every parent directory that will be created.
- **Executable gate scripts, never `zsh -f FILE` in a prompt.** The harness refuses
  the literal form ("runs zsh in a plain command… Refusing", stage 04 D1). Test
  scripts carry `#!/bin/zsh -f` and the exec bit; prompts and reports invoke them as
  `./path/to/script`.
- **Executors verify their base before touching anything.** Stage 04's worktree was
  handed over on an unrelated commit (D10). First action: `git rev-parse HEAD` equals
  the base named in the prompt; if not and the tree is clean, `git reset --hard
  <base>` and disclose it; if the tree is dirty, STOP.
- **Report evidence is captured after the final commit**, not mid-way (stage 02
  item 5 recorded a `git status` from before `git add`). Gate outputs quoted in a
  report come from a run on the committed tree.
- **One writer to `main` at a time.** Stage 06's merge failed to fast-forward because
  a second interactive Claude session had committed to `main` in the same checkout
  minutes earlier, and a `cmd | tail && next` chain kept going on `tail`'s exit
  status. Coordinator rules: (a) `git merge --ff-only` never sits in a pipeline;
  check its status directly; (b) before merging, `ListAgents` and message any other
  session working in this repo about the files in flight; (c) a merge that cannot
  fast-forward is inspected (`git log main..`), never pushed through.

### Added at the stage 10 retro (reports 05–09)

- **State the contract; mark enumerations "at least".** Three of the five stages had a
  prompt list that contradicted the prompt's own goal: stage 06 D2 (the `--image`
  precedence list vs "a user-supplied image is never rewritten"), stage 06 D3 (six
  named callers, where the stated goal needed nine more), stage 07 D3 (a `(qq)` recipe
  that cannot satisfy "on one line"). Executors resolved each correctly, but only by
  deviating. Prompts now lead with the behaviour that must hold, present any list of
  call sites or mechanisms as "at least", and say outright that the goal wins.
- **Every measurement a report asks for has a matching grant.** Stage 09 D1: the
  report questions needed `readlink /bin/sh` inside a container the grant did not
  cover. Before committing a prompt, walk its Report requirements and check each one
  can be answered inside the Allowed files and grants.
- **The wrong-base handover is standing behaviour, not a fluke.** It recurred in
  stages 05 (D1) and 07 (D1) after the stage 05 retro rule was written; the rule
  caught it both times. Launch messages therefore always carry the base SHA
  explicitly, in addition to the prompt naming its branch.
  *Addendum after stage 10 (D1 — the fourth occurrence in ten stages):* the likely
  source is the harness, not chance. Claude Code's worktree tool documents its base as
  governed by the `worktree.baseRef` setting, whose default `fresh` branches from
  `origin/<default-branch>` — so any prompt committed locally but not yet pushed is
  never on an executor's base. Stage 10 arrived on `bed0782`, which was exactly
  `origin/main`. Setting `worktree.baseRef` to `head` should remove the handover
  mismatch at the source; that is a user settings decision and is untested here, so
  the verify-then-reset rule stays either way.
- **A background coordinator does not write to `main`.** When the coordinating session
  is a background job, prompts land on an integration branch named in the launch
  message, stage branches merge into that, and the human merges the integration
  branch. "Prompts land on `main`" holds for interactive coordinators only. This keeps
  the one-writer rule true without a `ListAgents` round-trip per commit.

### Stage 10 retro addendum (second coordinator, same report range)

Two coordinator sessions ran this retro independently — the section above landed
first; these are the patterns it did not record:

- **Interpreter paths are a portability class, and `/bin/sh` is the only absolute
  one allowed.** `/bin/zsh` does not exist on Guix: stage 08 hit it (D4) after the
  coordinator's own prompt specified `#!/bin/zsh -f` — the stage 05 retro bullet
  above baked that spelling in — and `make check-jobs` died at error 127 on the Guix
  host for the same reason (stage 09 gates table). Executable scripts use
  `#!/usr/bin/env -S zsh -f` (Guix ships `/usr/bin/env`; macOS `env` has `-S` since
  10.15); prompts never spell an absolute interpreter path except `/bin/sh` for
  deliberately-POSIX scripts.
- **Push exactly once, after post-commit evidence is captured.** Stage 09 pushed,
  then amended twice, leaving a superseded remote branch that could not
  fast-forward and handing the coordinator a verification job. Executors do not
  amend after a successful push; if something must change anyway, disclose it and
  leave the remote ref to the coordinator.
- **Stage prompts name their host and the gates that cannot run there.** Since
  stage 08 the two machines diverge (no docker/tmux/launchctl on the Guix host; no
  podman on the Mac). A prompt that inherits a gate list without checking it
  against its host produces "impossible gate" confusion instead of evidence
  (stage 09 had to special-case `make check-jobs` mid-flight).

### Added at the stage 15 retro (reports 10–14)

- **Measurement harnesses get the same containment as tests, enforced by a tool,
  not a sentence.** Stage 14 D1: a throwaway harness set `TMUX_TMPDIR` under the
  scratchpad, the socket path came to 126 bytes, over the 104-byte `sun_path` limit
  this repo already documents for `ControlPath`, tmux fell through to the user's
  default server, and `kill-server` took down seven live Claude sessions twice. The
  variable was set; the grant said "private servers only"; neither helped. Stage 15
  adds `tests/jobs/private-tmux`, the only way any test or probe may reach tmux: it
  makes a short private socket dir, refuses over-long paths, and `exec`s tmux.
  Prompts name it; probes that touch tmux, docker, or launchd say their blast
  radius before running. Related: stage 10 D6, 11 D6, 13 D9 — measurement steps
  reaching outside the grants, small each time.
- **`worktree.baseRef=head` fixed the handover.** Stages 13 and 14 arrived on the
  exact base with no reset, after five wrong handovers in twelve stages. The
  verify-then-reset first action stays as the check that proves it each time.
- **Report-only amend before the single push is the sanctioned shape.** Stages 12
  (D6), 13 (D8) and 14 each captured gate evidence after the commit and folded it
  into the report with `git commit --amend` before pushing once. "One commit" and
  "evidence from the committed tree" conflict otherwise; this resolves it. Never
  after the push.
- **Version and release facts may come from a delegated web lookup, cited.** Stage
  14 D10 did so for fzf's CHANGELOG and the Guix/Termux package versions; the
  report names the sources. Acceptable; a claim without a source is not.
- **Test helpers are accreting per stage** (`eqlit`, `starts`, `haslit`, `hasntlit`,
  `nonzero`, per-suite `skip`). Four suites now carry near-duplicate helper sets.
  A shared `tests/jobs/lib.zsh` is a candidate for the stage after next; noted,
  not done here, because it touches every suite at once.

### Added at the close-out retro (reports 15–16)

The final retro of the EWM + job-runner pipeline. It covers the two reports the
stage 15 retro did not; see the Status note at the top for why there is no stage 20.

- **A grep gate whose natural failure is "matches nothing" is inverted — make
  emptiness the failure.** Stage 15 Q5: the prompt's own containment gate,
  `git grep -nE '\btmux\b'`, matched nothing (ERE has no `\b`) and so *passed* by
  finding zero direct tmux calls — the opposite of what it meant to check. Grep and
  absence gates spell the pattern with `rg` or `git grep -nP`, and assert a
  non-empty expected hit so an empty result fails rather than passes. This extends
  the stage 10 "measurement procedures, not expected numbers" rule to gate polarity.
- **A change-item that contradicts its own verification list is a prompt bug, not
  an "at least" gap — reconcile it before the prompt lands.** Stage 16 D3: change
  item 6 said the row status strips `> `, verification item 6 said it keeps the
  marker; the two halves prescribed different literal output for the same byte. The
  executor correctly followed the higher-ranked change item and the coordinator
  settled it in a follow-up commit — but that is post-merge cleanup the pre-launch
  verify step should remove. The stage 10 "enumerations are 'at least', the goal
  wins" rule resolves a *gap*; a direct contradiction between two prompt halves is
  different, and the author reconciles the two before launch.
- **Containment is a property of every shared user daemon, not only tmux.** Stage
  16 D2: an `emacsclient -a ''` probe started a stray Emacs daemon — the Claude
  shell's `TMPDIR` is `/tmp` while the user's socket is under `/var/folders/…/T`,
  so "auto-start if absent" fired against the wrong server. The stage 15
  private-tmux guard closed the tmux vector; this is the same shape through a
  different tool. Rule: a probe that can start or mutate a shared daemon (tmux,
  emacs, launchd, docker) names its target explicitly and never carries an
  auto-start flag (`emacsclient -a ''`, a bare `tmux` against the default socket, …).
- **The zsh/BSD trap catalogue is now worth writing down.** Reports 15–16 re-hit, at
  new sites, traps that each cost real debugging: `${(j: :)${(qq)arr}}` *inside*
  double quotes joins before `(qq)` runs (16 D10a — a spinning `shift 2` loop at
  three sites, the trap `tmux-run` already documents); `local path=…` / `local
  status=…` clobber zsh's tied `$PATH` array and the read-only `$status` (16
  D10b/c); `sed -- FILE` reads `--` as a filename on BSD sed (16 D11); and an awk
  `{ … }` inside `${(f)"$( … )"}` reports "closing brace expected" at EOF (15 D14).
  Prompts touching `.jobs.zsh` point at this list; the reserved names (`path`,
  `status`, `PATH`) and the `(qq)`-outside-quotes join have each bitten twice.
- **`tests/jobs/lib.zsh` is now scheduled debt, not a someday.** Flagged "stage
  after next" at the stage 15 retro, it grew a fifth near-duplicate helper the very
  next stage (16 D9/Q7: `ends`, plus the suite-local `smoke_fzf_*`). Rule: a
  retro-flagged cross-cutting consolidation is the next stage that would otherwise
  add a sixth duplicate — or it is authored as its own stage first. If this pipeline
  resumes as the module extraction, the consolidation is stage 17.
- **The shared-checkout guard earned its keep.** Stage 16 D1: a `dot-files` session
  from another Claude session appeared on the default server mid-stage; the stage 15
  private-tmux guard caught it, it showed in both snapshots, and the gate passed
  without the executor touching it. No new action — recorded as the confirmation
  that the "one writer to main" plus private-tmux pair holds under real concurrency.

## Planned module extraction (2026-09-27)

The [module extraction plan](../MODULE_EXTRACTION_PLAN.md) is the planning input
for the next branching-stage sequence. Its W01–W12 labels are work packages, not
reserved stage numbers. Continue the existing global sequence when prompts are
committed; no new stage or forecast is created by this link.

Before generation, reconcile the historical Discovered gates section above with
the current Makefile and the plan's verification contracts: the repository now has
job-runner and submodule test suites. Preserve earlier reports as historical
evidence and measure a fresh baseline for this work.

## Resumed 2026-11-19: overnight batch, stages 17–26

The pause at stage 16 ended with a ten-stage batch run in parallel on the
integration branch `overnight-1119` by an unattended coordinator, on the
`orb-guix` container. Shared rules for the batch are in
[overnight-1119-COMMON.md](overnight-1119-COMMON.md) and, for the four `check-*`
extractions, [overnight-1119-EXTRACT.md](overnight-1119-EXTRACT.md). This batch
is NOT the module-extraction sequence that `docs/MODULE_EXTRACTION_PLAN.md`
reserves "stage 17" for in prose; that plan's stage numbers are still to be
assigned when its charter interview happens.

### Added at the stage 20 retro (reports 17–25)

Stage 20 was a retro trigger, but the batch launched in parallel, so the retro
ran after the reports landed and covers 17–25 (26 was still executing).

- **`worktree.baseRef` is unset on orb-guix, so every worktree arrives wrong.**
  Ten of ten executors started on `ae4857d` (`origin/master`) and had to
  `git reset --hard` to the base. The stage 15 retro recorded `baseRef=head` as
  the fix; that setting lives per machine and was never made here. The
  verify-then-reset first action caught all ten. Setting it is a user decision.
- **A REPORT that quotes a Makefile recipe fails `git diff --check`.** Stages 19,
  22, 23, 24 and 25 each committed, failed G2 on a TAB-indented recipe line inside
  the report's own code block, and amended. Prompts that ask for a recipe in the
  report now say: put it in a fenced block at column 0 with no leading spaces
  before the TAB, and run `git diff --check` before the first commit.
- **"One report-only amend" was broken twice (19: three amends; 22: the amend
  also fixed a test fixture).** Both happened before the single push and both were
  disclosed. The rule that matters is "never after the push, and say what the
  amend carried"; the count is not worth policing. A non-report change found
  after the evidence run means re-running the evidence, which stage 22 did.
- **Three prompt premises were false, all caught by executors measuring.**
  Stage 17: 33 scripts / 11 warnings (measured 31 / 9 — the coordinator's count
  ran in a pipeline subshell and used a looser shebang match). Stage 25: "this
  host takes the orbstack branch" (the recipe keys on `os`, which is `linux`).
  EXTRACT: "recipes run under dash here" (Guix make uses bash-minimal; see that
  file's Correction). The rule already exists — measured facts over guesses —
  and the coordinator broke it by copying a claim from the problem stack without
  running the probe. A number or a host fact in a prompt comes with the command
  that produced it, run on the stage's host.
- **`make check-jobs` proves little on orb-guix.** `smoke.zsh` stops at its first
  tmux-server assertion (4a: `server exited unexpectedly`), so 72 assertions run
  and everything after is unreached; `podman-live.zsh` skips whole; `claude-smoke`
  fails 111 of 164 on the unmodified base. Stage 18's reading, unconfirmed
  because it was not granted a tmux probe: the tmux binary is the aarch64 Guix
  build in an x86_64 (Rosetta) userland. Until that is fixed, a stage whose
  evidence is the job suites names the Mac as its host.
- **Parallel stages that all want the Makefile: split the script from the
  wiring.** Stages 19 and 22–25 delivered a script and a test and listed the
  exact Makefile lines under Open questions; one later stage adds them all.
  Nine stages ran at once with one Makefile writer and no merge conflict between
  them. The cost is a window where a recipe and its extracted script must agree,
  covered by an equivalence diff per stage.
- **The harness refused some compound git commands and `git config
  core.hooksPath` in scratch clones** (stages 17, 19, 21, 23). Executors worked
  around it by running commands separately and by copying the hook into
  `.git/hooks`. Prompts should not prescribe either form.
- **`main` moved under the batch.** Two commits landed on `main` from another
  session while the batch ran (`4a27c9c`, `f692f69`), one of them editing the
  same `check:` line as stage 17. The integration-branch rule kept that to one
  inspected merge instead of a race.

### Addendum after the serial wave (reports 26–29)

- **Never run `make` with no goal, whatever the flags.** The default goal is
  `apply`. Stage 29's executor ran `make -qp` bare for a target list, and the
  coordinator did the same once while merging `main`. Nothing ran — `apply`'s
  first prerequisite has a non-recursive recipe, so `-q` stops there — but GNU
  make executes any recipe line spelling `$(MAKE)` even under `-n`, `-q` and
  `-t`, so "it was only a dry run" is not a guarantee. For the rule database use
  `make -pq <a goal with no recipe>`; for a dry print name a goal whose recipe
  has no literal `$(MAKE)`. Prompts now say this in their safety constraints.
- **Merging someone else's branch is its own stage shape, and it worked three
  times (21, 27, 29).** `git merge --no-ff --no-commit`, resolve, and carry the
  report in the merge commit, so the original commits keep their hashes. The
  prompt lists what the branch set out to do, and the executor shows where each
  thing lives after the merge. A Blocked condition of the form "the base already
  carries an equivalent fix" needs the word *whole*: stage 27 met a one-line
  partial equivalent and had to judge it.
- **A branch's script arrives under the gates that exist now, not the ones it
  was written under.** `install-bazel.sh` predates `check-shell`; the stage
  allowed only error-level fixes and left one info finding. That is the right
  default for a file whose author is not the executor, and it means COMMON's
  "0 findings at default severity" applies to scripts a stage writes, not ones
  it merges.
- **The wiring stage paid for the split.** Stage 28 replaced four recipes in one
  reviewed change with a 44-cell equivalence table, and found the one thing the
  per-stage proposals got wrong (`$(MAKE)` in a thin line defeats `-n`). Its
  open question is real: each recipe's comment block now exists in the Makefile
  and in the script header, and one pair has already drifted.

### Added at the stage 40 retro (reports 30, 31, 33, 38, 39)

Stages 32 and 37 have prompts and no reports (32 is blocked on the stack; 37's
worktree is a prunable leftover), so the five reports since the last addendum are
30, 31, 33, 38 and 39. Patterns, each with what changed:

- **Three executors arrived on `origin/master` (30, 31, 33) and reset by hand.**
  Root cause: the remote's HEAD still pointed at `master`, so a fresh worktree
  branched from the wrong default. Fixed 2026-12-07 with
  `git remote set-head origin main`. Launch messages keep naming the base SHA,
  and the executor checks `git merge-base --is-ancestor <base> HEAD` before its
  first edit instead of trusting where the worktree opened.
- **Two new test files are not run by `make check` (38: `tests/hygiene/list-smoke.py`;
  39: `tests/prob/format2-smoke.sh`)**, because the Makefile was outside the
  allow-list. A prompt that adds a test file allow-lists the Makefile lines that
  register it, or says in so many words that the wiring is the coordinator's
  follow-up. Both orphans are owed; stage 40a owns the Makefile, so they are
  wired after it merges, not during it.
- **The pre-commit hook is silent in agent worktrees (31):** `core.hooksPath`
  is set by `make install-hooks` in the main checkout only. Nothing a stage
  relies on may depend on the hook's NOTE; the reviewer reproduces the hook's
  check itself, and a launch message may ask the executor to run
  `git config core.hooksPath githooks` in its worktree.
- **The executor was launched from a different repo's worktree (39)** and made
  its own dot_files worktree at the base SHA, next to the stage worktrees. That
  worked and is now the rule when the coordinator's session is not in dot_files:
  the launch message names the worktree path, the branch and the base SHA, and
  the coordinator removes the worktree after the merge.
- **A baseline measured before the base moves is stale at launch (33: 11
  warnings in the prompt, 9 on the base).** Every number in a prompt carries the
  SHA it was measured at, and the executor re-measures at the base and reports
  the difference as a deviation, as 33 did.
- **"Seen failing" needs a base run (39):** six assertions written against a
  behaviour that already worked on the base were reported as never seen red.
  Prompts that enumerate tests say which ones are expected to fail at the base,
  and the executor runs the new tests once at the base before the change.

### Added at the stage 45 retro (reports 40–44)

Five reports, 40 (two attempts), 41, 42, 43 and 44. Patterns, each with what
changed:

- **A Definition-of-Done target that breaks the ground rules (40, 43, 44).** Stage
  40's baseline `make check` took the live radicle node down on minius; 43 and 44
  were told `launchctl` is forbidden and also told to run `make check-tasks-tests`,
  which runs `launchctl` on its own test labels. Before launching, read every DoD
  target's recipe, and the scripts it calls, for `launchctl`, `kill-server` and
  writes outside the worktree. Either name the exception in the ground rules (a
  suite's own test labels are allowed; a leftover is booted out and reported) or
  name the narrower suite instead of the target. A target that is red at the base is
  named with the exact failing assertions, as stage 44 did, and the prompt says
  once that a pre-existing red named there is not a Block.
- **The executor contract and the prompt disagreed about test files (43, 44).** The
  contract forbids editing an existing test file; prompts that said "extend
  `smoke.zsh`" got a new file and a deviation (44 D1). A prompt that adds tests asks
  for a NEW test file and allow-lists the Makefile line that runs it.
- **Reads beyond the listed files (43 `ps -E`, 44 D3).** Checking a vendor claim
  without running the agent keeps needing reads the prompt did not list. The ground
  rules now list the read categories up front: installed package metadata, strings
  of the installed binary (`grep -a`, `strings`, `file`), the command text of hooks
  registered in `settings.json`, and those tools' own hook scripts, read and never
  run. Never environment values, tokens, or a transcript's contents. The report
  discloses each read.
- **Host quirks cost every executor the same discovery (40 D3, 41, 43, 44).** On
  minius `stat` and `date` are GNU (`stat -f` and `date -j` fail; report 40), a Make
  variable built from `$(CURDIR)` names the worktree in a worktree (41), and
  `python3` is a pyenv shim with a startup cost. The coordinator's own observations,
  not in the reports: tmux 3.8 answers `show-options -t =name` with nothing and needs
  `=name:`, zsh does not word-split an unquoted variable, and `~/bin/<tool>` is a copy
  made by `make apply`, not a link. Prompts that touch these say so in the ground
  rules.
- **Adversarial prompt review earned its cost (by the coordinator's count, not in
  the reports: 43, 8 findings; 44, three rounds and about 19, including a hook-order
  bug and an inherited-guard bug that would have silently disabled the hooks for
  nested sessions).** Launch only when a review has
  no blocking finding, apply the fixes, then run a narrow re-review of the fixes
  alone. When the preferred reviewer is rate-limited, say which model reviewed.
- **Third-party runtime behaviour is the weakest part of any test (44).** Denial and
  interrupt strand the state file as `blocked` or `working`; no test could show it,
  and a real interactive session after the merge did. A prompt that depends on a
  runtime lists "things only a real run can settle", the coordinator plans the live
  check, and the NEXT stage's prompt encodes what the check found before it is
  authored (stage 45 does).
- **Stated minimums produced honest reports (43).** "At least 20 working
  observations, otherwise insufficient data" gave a report that said so. Prompts
  that ask for a measured rate keep stating the minimum.
