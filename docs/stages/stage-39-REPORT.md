# Stage 39 — REPORT: session ids `t-`, both prefixes, both stack formats

Status: DONE (one commit, not pushed; dot_files is public, the coordinator merges).

- Branch: `stage-39-session-ids`, from `main` at `d67bcc18f6f30811b7ee6d377eff8352a2c32133`.
- Host: `orb-guix` (`hostname` = `orb-guix`), as the prompt's `Host:` line requires.
- Worktree: `/root/dot_files/.claude/worktrees/stage-39-session-ids` (see Deviation 1).
- Commit message: `feat(jobs): mint t- ids, read both id prefixes and both stack formats, add prob-format-migrate`

## Needs probes (run first, all exit 0)

```
$ tmux -V          -> tmux 3.6b                                   rc=0
$ zsh --version    -> zsh 5.9.1 (aarch64-unknown-linux-gnu)        rc=0
$ python3 --version-> Python 3.12.12                              rc=0
```

## Checklist echo

| Prompt item | Done | Where |
|---|---|---|
| `bin/job-id-prefixes`, `PREFIX<TAB>VERSION<TAB>NOTE`, `#` comments, current = highest version | yes | `bin/job-id-prefixes` (`t-` 1, `jb-` 0) |
| Mint `t-` + four `[a-z0-9]`, collision-checked as today | yes | `.agent-jobs.zsh` `_agent_job_id_mint` (prefix from `_agent_job_id_prefixes`) |
| Read every listed prefix, with or without `HOST/` | yes | `.agent-jobs.zsh` `_job_rename_resolve`; `bin/prob-tree` `ID_RE`; `bin/prob-format-migrate` `id_regex` |
| File read once per call of mint / resolve, not at shell startup or per line | yes | `_agent_job_id_prefixes` is called once at the top of each of the two functions; nothing reads it at source time |
| `prob-tree` reads `- Format: N` per root (absent = 1), formats 1 and 2 | yes | `bin/prob-tree` `root_identity()` |
| Unknown format shown as-is + one-line stderr warning, not guessed | yes | root line carries `Format: 9 (unknown; not read)`; stderr `prob-tree: <file>: <handle>: unknown \`Format: 9\`; ...` |
| Parse once at the boundary into one record (`session_id`, `conversations`) | yes | `parse_stack` calls `root_identity` for every root; the rest reads `root["session_id"]`, `root["conversations"]`, `root["format"]` |
| `:180` (liveness) and `:427` ("this session") compare against `Conversation:` in format 2 | yes | `liveness()` asks every conversation uuid newest first; `me` tests `session in r["conversations"]` |
| Id lookup works for either source of the id | yes | `job_id_of()` returns `root["session_id"]` |
| Root heading NOT parsed differently | yes | heading parse untouched |
| `bin/prob-format-migrate STACKFILE [--apply]`, dry run by default, exit 0 / 2 | yes | new file |
| Tests 1–11 | yes | `tests/prob/format2-smoke.sh` (1, 2, 4–9, plus 3 again), `tests/prob/job-line-smoke.sh` (3), external record (10), gates (11) |
| Commands keep their names; nothing renamed | yes | no function, file or `logs/<task>.job` renamed |
| No live state touched; `agent-assign-ids`, `job-rename`, the converter never run live | yes | test 10 below |

## Gates: baseline (unmodified `d67bcc1`) and final

All gates were run in the worktree on orb-guix. Full outputs are long; the deciding lines are quoted verbatim.

| Gate | Baseline | Final |
|---|---|---|
| `make check` | `==> all checks passed`, rc=0 | `==> all checks passed`, rc=0 |
| `zsh tests/jobs/hibernate-smoke.zsh` | `hibernate-smoke: 45/45 passed`, rc=0 | `hibernate-smoke: 45/45 passed`, rc=0 |
| `sh tests/prob/job-line-smoke.sh` | `job-line-smoke: ok`, rc=0 | `job-line-smoke: ok`, rc=0 (5 new `t-` assertions added) |
| `zsh tests/jobs/claude-smoke.zsh` | `claude-smoke: 338/338 passed, 6 skipped, 344 total`, rc=0; failing list: **empty** | `claude-smoke: 338/338 passed, 6 skipped, 344 total`, rc=0; failing list: **empty** |
| `make check-shellcheck` | `version: 0.10.0`, rc=0 | `version: 0.10.0`, rc=0 |
| `python3 -m py_compile bin/prob-tree bin/job-ids bin/prob-format-migrate` | (prob-tree, job-ids) rc=0; prob-format-migrate did not exist | rc=0 |
| `sh tests/prob/format2-smoke.sh` (new) | did not exist; see "seen failing" | `format2-smoke: ok (47 checks)`, rc=0 |
| `make check-prob-tests` (extra, not required) | — | `mark-smoke: sweep ok`, `mark-smoke: ok`, `import-smoke: ok`, `job-line-smoke: ok`, rc=0 |

`make check` baseline vs final differ only in temp-dir names, test timings and one
line: `check-shell: 55 sh/bash/dash scripts in bin/ checked, 24 other files skipped`
became `... 26 other files skipped` (the two new `bin/` files are not sh/bash/dash).

claude-smoke: the coordinator's 2026-12-04 figure (160/188, 5 skipped, a failure
list) is not what this machine measures today on the base: 338/338, 6 skipped,
no failures. Measured, not copied. The two edited assertions pass after the change:

```
baseline: 311:  ok   … of the form jb-xxxx
baseline: 406:  ok   … each record holds an id of the form jb-xxxx
final:    311:  ok   … of the form t-xxxx
final:    406:  ok   … each record holds an id of the form t-xxxx
final:    315:  ok   a relaunched session comes back with its id
final:    417:  ok   a session relaunched afterwards comes back with the id
```

### `make check-shellcheck` scope

The target only checks that ShellCheck is installed and prints its version
(`Makefile:480-482`); it checks no file. Its sibling `check-shell` (part of
`make check`) lints `bin/*` files whose shebang is sh/bash/dash; the two new
`bin/` files are outside that scope (`bin/job-id-prefixes` is data with no
shebang, `bin/prob-format-migrate` is Python), and `tests/` is outside it
altogether. So I ran ShellCheck directly on the changed and new shell tests:

```
$ shellcheck -S warning tests/prob/format2-smoke.sh tests/prob/job-line-smoke.sh
rc=0
```

At `-S style` there are three `info` findings in `format2-smoke.sh`, all
intentional (SC2016 x2: backticks inside single-quoted grep patterns are meant
literally; SC2015: `A && B && C || fail`, where `fail` is meant to run if any
test fails). `.agent-jobs.zsh` is zsh, which ShellCheck does not parse; `zsh -n
.agent-jobs.zsh` exits 0.

## New assertions seen failing before the change (how)

`git archive d67bcc1` was unpacked into a scratch directory, the NEW test files
were copied over the base ones, and in that scratch copy only, `fail()` was
changed by `sed` to print `FAILED: ...` and NOT exit, so every assertion ran
against the base code and reported itself.

- `format2-smoke.sh` against base: **32 of 47** assertions FAILED. The other 15 passed
  on the base by design: they are guards that a correct base already satisfies.
  - test 1 (4 of 4 failed), e.g. `FAILED: 1: minted 'jb-aaaa', not t- and four [a-z0-9]`
  - test 2, `_job_rename_resolve`: `t-aaaa`, `HOST/t-aaaa`, `elsewhere/t-aaaa`, unknown `t-zzzz`
    failed (`test: nothing is named 't-aaaa': no agent job, no session ...`). Passed on base:
    all six `bin/job-ids resolve` assertions and `_job_rename_resolve jb-bbbb` (see Deviation 3).
  - test 3: `a format-1 t- id was not looked up to the current name` failed.
  - test 4: 3 failed; passed on base: "a format-1 root with another uuid is marked" (guard).
  - test 5: 3 failed (not shown, no warning, warning not one line); passed on base: "no id
    guessed", "the root after the unknown one rendered", "its entries rendered" (guards).
  - test 6: 3 failed; passed on base: "another format-2 root is marked" (guard).
  - tests 7–8: the program did not exist (`prob-format-migrate: not found`); 13 failed, incl.
    `usage/unreadable exits: 127 127 127 (want 2 2 2)`. Passed on base: "the dry run wrote
    the file", "a closed session's job line was touched", "prob-tree renders the converted
    root differently" (trivially: nothing was converted).
  - test 9 (2 assertions) passed on base: nothing converts anything there.
- `job-line-smoke.sh` against base: 4 of the 5 new `t-` assertions FAILED
  (`a t- id was not looked up to the current name`, `the stale recorded name of a t- root is
  still shown`, `a t- id with no record should show beside the recorded name`, `another
  machine's t- id must not be looked up here`); the fifth ("another machine's t- root took
  this machine's name") is a guard that passes on base.
- `claude-smoke.zsh` (edited file, unmodified `fail` handling) against base code:

  ```
  311:  FAIL … of the form t-xxxx
  406:  FAIL … each record holds an id of the form t-xxxx
  claude-smoke: 336/338 passed, 6 skipped, 344 total
  rc=1
  ```

  Exactly the two edited assertions fail on base; with the change they pass (338/338).

## Test 10: no live state touched

`find` (path, size, mtime) plus `sha256sum` of every file of `~/.local/share/agent-jobs`
and of `~/Repos/ds/central-command/docs/problem-stack/` were recorded before the
baseline runs and after the last test run (which includes the base-code
claude-smoke "seen failing" run):

```
before: 7efcc0e5834b7fa482bf59c7e736de81f7bbd52b53ec02a45a0267aee74cfdbc  live-agentjobs (286 lines)
after:  7efcc0e5834b7fa482bf59c7e736de81f7bbd52b53ec02a45a0267aee74cfdbc  live-agentjobs
before: c71e01667793eff8655e1d835ee619fd6913f8d8bd235f630de3f6efcd10d5b3  live-stack (9 lines)
after:  c71e01667793eff8655e1d835ee619fd6913f8d8bd235f630de3f6efcd10d5b3  live-stack
diff before after: no output, rc=0 (both)
```

Identical, mtimes included. The user's default tmux server: claude-smoke's own
final assertion `the user's default tmux server is untouched` passed in every run;
`format2-smoke.sh` and `job-line-smoke.sh` start no tmux server, unset `TMUX`
and use a scratch `TMUX_TMPDIR` under a short `mktemp -d` path.

## Every `jb-` hit at the base, and what was done

`grep -rn 'jb-' --exclude-dir=claude --exclude-dir=private --exclude-dir=.git .`
at `d67bcc1` (the submodules `claude/` and `private/` are not checked out in the
worktree and are not to be edited; `docs/stages/` holds no `jb-` except this
stage's prompt):

| Hit | Disposition |
|---|---|
| `.agent-jobs.zsh:12` header `(jb-xxxx; ...)` | prose: now `t-xxxx; legacy jb-xxxx ids are still read; bin/job-id-prefixes lists the prefixes` |
| `.agent-jobs.zsh:297` "Job ids" comment | prose: names the current prefix of `bin/job-id-prefixes` (`t-`; `jb-` before 2026-12-06, still read) |
| `.agent-jobs.zsh:327` `id=jb-` | code: `id=$prefix`, the current prefix read from the list |
| `.agent-jobs.zsh:2046-2047` comment | prose: `t-xxxx`, `HOST/t-xxxx`, every listed prefix |
| `.agent-jobs.zsh:2053` `*/jb-*` | code: loop over the listed prefixes |
| `.agent-jobs.zsh:2058` `jb-????` | code: loop over the listed prefixes |
| `bin/job-ids:7` docstring | prose: `t-xxxx` / `HOST/t-xxxx`, legacy `jb-xxxx`; a note that the prefixes live in `bin/job-id-prefixes` |
| `bin/prob-tree:198` docstring | prose: `t-xxxx`, legacy `jb-xxxx`; format 1 / format 2 sources |
| `bin/prob-tree:223-224` `\bjb-[a-z0-9]{4}\b` | code: `ID_RE`, built from the list; `job_id_of` reads the parsed record |
| `tests/prob/job-line-smoke.sh:4` comment | prose: `t-xxxx; legacy jb-xxxx, both read` |
| `tests/prob/job-line-smoke.sh:26,34,56,63,69,76,78,80,81` | kept unchanged (legacy cases must still pass); `t-` variants added |
| `tests/jobs/claude-smoke.zsh:1058` | `jb-` shape -> `t-` shape (allowed edit) |
| `tests/jobs/claude-smoke.zsh:1293` | `jb-` shape -> `t-` shape (allowed edit) |
| `docs/stages/stage-39-PROMPT.md` | history; untouched |

After the change, `jb-` remains only in prose naming the legacy prefix, the data
file, the legacy test cases, and fixtures of the new test.

## `git diff d67bcc1 --stat` (before this report was added)

```
 .agent-jobs.zsh              |  78 ++++++++++---
 bin/job-id-prefixes          |  11 ++
 bin/job-ids                  |   9 +-
 bin/prob-format-migrate      | 221 +++++++++++++++++++++++++++++++++++++
 bin/prob-tree                | 137 +++++++++++++++++++----
 tests/jobs/claude-smoke.zsh  |   4 +-
 tests/prob/format2-smoke.sh  | 253 +++++++++++++++++++++++++++++++++++++++++++
 tests/prob/job-line-smoke.sh |  42 ++++++-
 8 files changed, 714 insertions(+), 41 deletions(-)
```

plus `docs/stages/stage-39-REPORT.md` (this file).

## Deviations

1. **Worktree location.** The executor was launched in an isolated worktree of a
   different repository (central-command). It did not cd into the shared dot_files
   checkout to edit; it created a dot_files worktree on the stage branch with
   `git -C /root/dot_files worktree add -b stage-39-session-ids
   /root/dot_files/.claude/worktrees/stage-39-session-ids d67bcc1` (next to the
   existing stage worktrees) and did all work there. The shared checkout shows an
   uncommitted `m remindme/private` (submodule) that is not mine; left alone.
   The worktree must be removed by the coordinator after merging.
2. **Tests 1 and 2 live in `format2-smoke.sh`.** The allow-list has no other new test
   file, and `claude-smoke.zsh` may only change its id-shape assertions. So the
   minting test (a fake `od` on `PATH` standing in for `/dev/urandom`, a fixture
   registry holding `t-aaaa`) and the resolve tests sit in `format2-smoke.sh`, which
   is therefore broader than its name. Test 3 is in `job-line-smoke.sh` as asked and
   repeated in `format2-smoke.sh` beside the format-2 root it is compared with.
3. **`bin/job-ids resolve` needed no code change.** It never knew the prefix: it
   matches WHAT against ids exactly as recorded, and treats any `X/` as a host. So
   `t-xxxx`, `HOST/t-xxxx` and `jb-xxxx` already resolved on the base, and those
   six assertions of test 2 were NOT seen failing (they passed on base). Only its
   docstring changed. The zsh resolver used by `job-rename` (`_job_rename_resolve`),
   which did hard-code `jb-`, is the one that changed, and its `t-` assertions were
   seen failing.
4. **The prefix list is read by four small readers, not one.** zsh
   (`_agent_job_id_prefixes`) and two Python scripts (`prob-tree`, `prob-format-migrate`)
   each parse `bin/job-id-prefixes`; a shared Python module is not on the
   allow-list. The data lives in one place; the ~15-line readers are duplicated.
   They differ on a bad line: zsh and the migrator stop (they write), `prob-tree`
   (read-only display) skips the line and warns.
5. **Fallback location.** Like `_agent_pause_check` does for `bin/mr-agents`, the
   readers look beside the running file first and then in `~/dot_files/bin/`
   (`.agent-jobs.zsh` may be loaded from a copy without `bin/` next to it). No
   prefix is ever assumed: if neither file is readable, minting and id resolution
   fail with a message, and `prob-tree` recognises no ids and says so on stderr.
6. **Behaviour widening in `prob-tree`.** The "this session" comparison now strips
   backticks from `Session:` (format 1) and from each `Conversation:` uuid; the old
   code compared the raw text. A Session value in backticks would now match.
7. **`prob-format-migrate` is stricter than the prompt states**, per guardrail 6: it
   refuses (reports and leaves alone) a root whose `Session:` is not exactly one
   conversation uuid, one with two `job:` or `Format:` lines, a `job:` or `Session:`
   line with continuation lines, or a `job:` line with no id. An explicit
   `- Format: 1` line is replaced by `- Format: 2`. `Session:` is written without
   backticks and keeps a `HOST/` prefix when the `job:` line had one. `- Format: 2`
   is inserted as the first line of the field block. The field block is the lines
   after the `###` heading up to the first blank line or heading, inside
   `## Sessions` only (closed sessions and resolved entries are never touched,
   asserted in test 8).
8. **The unknown-format display.** "Shown as-is" is rendered as the root line with
   `(…; Format: 9 (unknown; not read))` in its parenthesised bits, no id and no
   "this session" marker for that root; the warning is one stderr line per unknown
   root per run.

## Open questions

1. `format2-smoke.sh` is not wired into any make target: `check-prob-tests`
   (`Makefile:2921`) lists the other `tests/prob/*.sh`, but the Makefile is not on
   the allow-list. Suggest adding `@sh tests/prob/format2-smoke.sh` there.
2. A task or session literally named `t-` plus four characters (e.g. `t-1234`) is now
   read as an id by `_job_rename_resolve` (as `jb-????` names were before). Probably
   harmless; worth a rule that task names must not look like ids.
3. `id_pattern` in `prob-tree` uses `\b` before the prefix, so `foo-t-abcd` on a
   `job:` line would yield `t-abcd` (a `-` is a word boundary). Same class of
   looseness as the old `\bjb-` regex; unchanged in kind.
4. Format-2 root naming (`### <agent>-<uuid8>`) is undecided per the prompt; untouched.
5. The coordinator's claude-smoke baseline (160/188, 5 skipped) does not match this
   machine today (338/338, 6 skipped, 0 failures, on unmodified `d67bcc1`).

## What remains for later stages

- **Writers of `Format: 2`:** the prob-push skill text (in the `claude/` submodule, not
  edited here) and central-command `docs/problem-stack/README.md` still describe
  format 1; nothing writes format-2 roots yet.
- **`agent-assign-ids` on live sessions:** 0 of 30 live registry records have an id
  (coordinator's measurement); running it (now minting `t-`) is a live step for the
  coordinator.
- **The converter on live files:** `bin/prob-format-migrate` has only been run on
  fixtures in a scratch directory. Running it (dry run first) on
  `central-command/docs/problem-stack/*.md` is a live step, and only converts roots
  that already have a `job:` line (none today, per the coordinator).
- Dropping the word "job" from command names (a later stage, per the prompt).
