# Project status index

An at-a-glance map of the large, multi-stage projects described across `docs/`.
This file is **derived**: the authoritative status for each project stays in the
`**Status:**` and per-stage lines of the linked doc. When those change, update the
one-liner here too.

**How status is tracked in this repo** — so this index is read for what it is:

- **Branches are in-flight only.** A task gets a branch and worktree at its first
  edit (`worktree-start`) and loses them on merge (`worktree-ship`). The branch
  list therefore shows what is *being worked right now*, never the backlog or what
  is finished. There is **not** a standing branch per remaining task.
- **Durable per-task status is in the docs** — the stage PROMPT/REPORT pairs and
  the `**Status:**` lines in each plan. This index summarises those.

## Large projects still in flight

| Project | State | Next action | Source of truth |
| --- | --- | --- | --- |
| **Overnight batch, stages 17–31** | **All of stages 17–31 are on `main`; the macOS checks ran on `minius` on 2026-11-20 and every suite in them passes** (stage 31 reached `main` in `116de1f`). Thirteen stages ran on `orb-guix` on 2026-11-19/20, each merged into the integration branch after a mechanical review and a gate rerun on the union; `main` later fast-forwarded to `63316b7`, which carries stages 17–30. Several are proven only by stubs for their macOS and Termux branches. **Stage 30** (2026-11-20) merged `main` back in: `adc9f28`'s pinentry label and container key pin replaced stage 26's wrapper and pin; stage 26's `bin/gpg-key-owner` and container note stay. Stage 30 also fixed the label for key IDs written `0x…` (`05c70c3`, a separate commit) and added `tests/gpg/pinentry-label.sh`. **Stage 31** renamed the eight test-suite targets to `check-…-tests` (`b738e03`; `check-jobs` → `check-jobs-tests`, and so on); the old names resolve through [`docs/language.md`](language.md). | **Run on `minius` natively, 2026-11-20.** Three macOS-only test-harness bugs were fixed in `76c901f`: macOS `/bin/sh` (bash 3.2) keeps a `VAR=x func` assignment after the call, and BSD `chmod` rejects `--` after the mode. With them, `make check-gpg-enrollment-tests` is **0 FAIL**: stage 30's labelled prompt passes under macOS `awk`, as do `key-owner.sh` and `pinentry-label.sh` (82/82, sh, dash and bash). In `make check-jobs-tests`, `smoke.zsh` passes **433/433**, 4a included (it stopped at 4a on `orb-guix`), so stages 18, 21 and 31 are proven. `claude-smoke.zsh`, which had never run before, passes **167/167**. Its 6 `agent-stash-pop` FAILs were the test's fault, not the product's: the second `$HOME` it uses to fake another machine shares the Mac's launchd domain, so the original agents were still loaded under the same labels. It now boots them out first (`b9a9c00`). `4620adf` gave smoke's N12 signal child 40 s instead of 10 to report, since it takes ~8 s on minius and failed about one run in two. `make check-jobs-live-tests` passes **61/61** against OrbStack's docker after `3c9ff06`. Before that it always skipped on minius, because it required podman, and its Q2 assumed rootless podman's uid mapping. **Done; nothing remains for this row.** | [`docs/stages/README.md`](stages/README.md) ("Resumed 2026-11-19") · [`overnight-1119-COMMON.md`](stages/overnight-1119-COMMON.md) · the `stage-17`…`stage-31` PROMPT/REPORT pairs |
| **Makefile recipes into `bin/` scripts** | **Started.** `check-home-ownership`, `check-gpg`, `check-tailscale` and `check-orbstack` are extracted and wired (stages 22–25, 28); `make check-shell` and the pre-commit hook guard `bin/` (stage 17). The root `Makefile` went from 4203 to 3870 lines. | Next read-only giants: `check-guix-container`, `check-channels-sync`, `check-system-secrets`, `check-session-coupling`. Then decide whether the `mk/*.mk` split is still wanted. Never extract `apply*`, `setup-non-guix-links`, `help`. | [`docs/stages/overnight-1119-EXTRACT.md`](stages/overnight-1119-EXTRACT.md) (rules, with a measured correction) · [`docs/MAKEFILE_STRUCTURE.md`](MAKEFILE_STRUCTURE.md) |
| **zefr (private bundle repo)** | **Inventory drafted, nothing moved.** One repo, `github.com/durantschoon/zefr`. Replaces the earlier two-module plan (`shell-jobs` / `agent-jobs`), removed 2026-12-17; R1-R6 stay open as defects (`docs/ZEFR_INVENTORY.md` section 1). | Fable review of the inventory, then the first move (Termux). | [`docs/ZEFR_INVENTORY.md`](ZEFR_INVENTORY.md) |
| **EWM (Emacs Wayland Manager) trial** | **Built and launched.** Stages 0–2 done (runs on `geeeks`, TTY2, software rasteriser). Stage 1.5 (Guix session integration) unsolved. | Run the Stage 3 daily trial and answer its two questions (pinentry prompt; `wlr_data_control`). Stage 4 (Guix packaging) is deliberately last. | [`docs/EWM_TRIAL_PLAN.md`](EWM_TRIAL_PLAN.md) · [pre-switch checklist](EWM_PRE_SWITCH_EVALUATION.md) · [user guide](EWM_USER_GUIDE.md) |
| **Agent capacity: how many agents run, and where** | **Planned, not started** (2026-11-25). On 2026-11-24 minius ran 30 agent panes and guix-dev 13; a build plus about 19 agents once exhausted the container's 8 GiB VM. Four versions: a per-host cap with cap-aware recovery and parking (v1), limits from measured memory with nested pools (minius holds the VM, which holds guix-dev) (v2), a queue (v3), dispatch across machines with checkpoints and leases (v4). | Build v1: `_agent_capacity HOST`, `agent_cap` in `machines.toml`, the count in `agent-status all`'s header, `agent-run` refusing at the cap, and recovery (including the Mac's launchd relaunch command) bringing back only the top N. | zefr `docs/AGENT_CAPACITY_ROADMAP.md` (moved there 2026-12-21) |
| **Stage 37: worktree sessions named after the main checkout** | **Implemented but never committed.** The work sits uncommitted in the container's worktree `/root/dot_files/.claude/worktrees/stage-37-worktree-session-name` (as of 2026-11-30): `_job_session_prefix` in `.jobs.zsh` (+65/-13) and a new `tests/jobs/worktree-name-smoke.zsh` (162 lines), last edited 2026-11-26. No stage 37 report exists. The branch holds only the prompt commit, already on `main`, so `git branch -d` would succeed: do **not** remove that worktree without saving the files. The container's `neon-stage-orchestrator` worktree also holds commits that are not on `main`. | Inside `orb-guix`: review the diff in that worktree against the prompt, run the gates, commit with a report, and merge; or decide it is abandoned and close it with the `worktree-cleanup` skill, which asks before discarding. | [`docs/stages/stage-37-PROMPT.md`](stages/stage-37-PROMPT.md) |
| **Overnight signing check (`gpg-overnight`, stages 33–35)** | **Stage 33 shipped on its own** (`0f14ea2`, 2026-11-30): `check-gpg` warns when the Mac's rendered `gpg-agent.conf` differs from `gnupg/gpg-agent.mac.conf`, and `setup-non-guix-links` re-renders it on macOS (`3eb45ce`). The drift it reports was real: minius kept a 1 h SSH cache against the template's 16 h until 2026-11-30. Stages 34–35 (a nightly "will signing work at 08:00?" check, its stamp and make target) have no prompts; the `gpg-overnight` branch is deleted. | Write the stage 34 prompt if the nightly check is still wanted. From the container only "cached or not" is readable, never a TTL (stage 33 report, open questions). | [`docs/stages/stage-33-PROMPT.md`](stages/stage-33-PROMPT.md) · [`docs/stages/stage-33-REPORT.md`](stages/stage-33-REPORT.md) |
| **Voice control for the job runner (`gemini-voice`)** | **In-flight on branch `gemini-voice`** (worktree `/Users/durant/dot_files_voice`); not yet on `main`. A phone/voice bridge to `tmux-dash`: `voice_server.py` (port 8642) + `gemini_agent.py` read live jobs and relay answers via each job's `extranotes`/`inbox`. | Test against a real job that writes a question to `extranotes`, then polish the CLI loop into a Gradio UI or the Gemini Live API (voice-to-voice). | `docs/voice-handoff.md` *(lives on the `gemini-voice` branch, not `main`)* |

## Open follow-ups from the job-runner close-out

These were recorded at the pipeline close-out (reports 14–16). None is blocking.

| Item | Kind | State |
| --- | --- | --- |
| Claude-side `/recap` skill | `claude` submodule edit, then `make claude-publish` | **Not done** — the one functional gap; stage 16's recap story is half-landed without it. |
| `tests/jobs/lib.zsh` consolidation | Executor stage (ran as **stage 18**) | **Done, on `main`, proven on macOS**: on `minius` (2026-11-20) `smoke.zsh` passed 433/433 and `tee-smoke.zsh` 48/48 through the shared helpers, after `76c901f` fixed a BSD `chmod` call in the 15g self-test. `podman-live.zsh` (`make check-jobs-live-tests`) passes 61/61 against docker since `3c9ff06`. `claude-smoke.zsh` keeps its own helpers by design; it passes 167/167 since `b9a9c00`. |
| `smoke.zsh` 4a fails on `orb-guix` (`server exited unexpectedly`) | Diagnosis, needs a granted tmux probe | **Open, `orb-guix` only**: a freshly started scratch tmux server dies there, so only 72 assertions run. 4a passes natively on `minius` (2026-11-20), so the cause is in the VM. Unconfirmed reading (stage 18): the aarch64 Guix tmux in an x86_64 Rosetta userland. |
| Stale macOS Login Items (`stage15probe-t1` + 10 old `job-tee` rows) | Manual admin (`sfltool resetbtm` / Settings) | **Pending** — needs admin; no code change. |

The deferred robustness questions from reports 14–16 were migrated into the module
plan's **M1 backlog** (its 2026-11-09 amendment), mapped to their work packages.

## Recently completed (for context)

| Project | Landed |
| --- | --- |
| Job-runner stage pipeline (stages 01–16) | `main` — all stages merged and green; close-out retro done. Follow-on work continues as the module extraction (stage 17+) above; non-blocking follow-ups below. |
| Register-a-machine checklist (`make register-machine`, role-aware `seed-linux`) | `main` (`7c58236`) |
| Disk floor — refuse `make apply-guix-packages` under 20 GiB on `/` | `main` (`e76c821`) |

## zefr baselines (2026-12-17, `main` at 94327b8, tag `pre-zefr` = 9d9fbef)

Recorded before step 0 so a failure that already existed is not blamed on the
move. `make check-tasks-tests` stops at `no-job-word`, so the later suites were
run one by one.

| Suite | Result |
|---|---|
| `make check` | all checks passed (shellcheck: 25 warnings, 0 errors) |
| `tests/tasks/compat-smoke.zsh` | 146/146 |
| `tests/tasks/smoke.zsh` | 466/466 |
| `tests/tasks/claude-smoke.zsh` | 364/364, 17 skipped |
| `tests/tasks/hibernate-smoke.zsh` | 43/45 (2 failing already) |
| `tests/tasks/watchdog-smoke.zsh` | 47/94, 1 skipped (47 failing already) |
| `tests/tasks/no-job-word.zsh` | 1 hit: `.shared.zshenv:195` (stops `make check-tasks-tests`) |

Manifest of what moves where: `docs/zefr-manifest.tsv`. Plan: `docs/ZEFR_INVENTORY.md`.

## zefr extraction: PAUSED 2026-12-17 (a safe stopping point)

**To resume, read [`docs/ZEFR_RESUME.md`](ZEFR_RESUME.md) first.**

Stopped on purpose, on Fable's advice, after the first flips showed that moving the
leaves while the trunk stays live creates mixed pairs. State:

- **Flipped to forwarding stubs in `bin/` (run zefr's copy):** git-worktree-prune-safe,
  shared-dirs, mr-deregister, pushahead-private, launchd-login-ls, mr-register-worktree,
  mr-hygiene, tmux-hygiene, push-recovery, agent-repo-rename, agent-resume, prep-overnight,
  priority_roll.py, git-safe-to-delete. (`mr-worktree-add` was moved back to a real file:
  every `mr update` of an envelope repo runs it.) Termux files live only in zefr.
- **Still the live copies in dot_files:** `.tasks.zsh`, `.agent-tasks.zsh`, `.jobs.zsh`,
  `.agent-jobs.zsh`, `herdr.zsh`, `mr.zsh`, `homebase`, `task-tee`, `agent-login-check`,
  `agent-watchdog`, `mr-agents`, `claude-launch`, `agent-state-*`, `prob-*`,
  `worktree_hygiene.py`. zefr holds converted copies of these (hooks and settings
  instead of the owner's paths); `make check-zefr-drift` says how far they differ.
- **Rule until they move:** edit dot_files first, mirror into zefr the same session. The
  runner closure (everything in that list, with `agent-login-check` and the `.aliases`
  loaders) moves **in one step on a branch**, tested in both repos, not piecemeal.
- **Last known good with every script a real file:** `af0fa02`. Each flip is its own
  merge commit and can be reverted one at a time (`git revert -m 1 <merge>`).
- **Before more work, on every machine:** `cd ~/dot_files && git pull`, make sure zefr is
  cloned (`mr-clone --canonical zefr`, then `bin/zefr link <path>`), and `bin/zefr where --all` shows
  the settings. A machine that pulled dot_files without zefr gets exit 69 and a hint from
  the stubs; the homebase tick logs "mr-hygiene: skipped" instead of failing.
- **Not touched on purpose:** `agent-repair` (38 stored definitions have unrelated pending
  repairs; the stored `agent-login-check` path stays valid because it is still a real file).

