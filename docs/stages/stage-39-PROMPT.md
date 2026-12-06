# Stage 39 — session ids: mint `t-`, read both prefixes and both stack formats

Branch: `stage-39-session-ids`, based on `main` at the SHA named in the launch
message. Host: `orb-guix`. Merges back into `main` (the coordinator merges and
does NOT push: dot_files is public).

Needs: `tmux -V` (a tmux that can run a private server: the existing
`tests/jobs/*smoke.zsh` do), `zsh --version`, `python3 --version`.

## Motivation (decided 2026-12-06, central-command `docs/DECISIONS.md`)

Durant replaced the job id prefix `jb-` with `t-` ("The id prefix `jb-` is
replaced by `t-`"), made the id protocol versioned by prefix, and made a stack
root's format versioned per root ("The format version is per root and fixed for
a session's life"). The word "job" is dropped in prose; the commands keep their
names (a later stage). Measured by the coordinator on orb-guix, 2026-12-06: the
id code is on `main` (`5f16474`, `3074d30`) but **no id has been minted here**:
0 of 30 registry records have an `id=` line, no live tmux session has
`@job-id`, and no stack root has a `job:` line. So there is nothing to re-mint;
this stage changes what is minted and what is read, and adds a converter that
is never run against live data.

## The change

Three parts, all backward compatible: after this stage a `jb-` id and a
format-one root still work exactly as before.

### 1. One list of id prefixes, and minting `t-`

A data file `bin/job-id-prefixes`, one prefix per line, `PREFIX<TAB>VERSION<TAB>NOTE`,
`#` comments allowed:

```
t-	1	current: minted for new sessions
jb-	0	legacy: read, never minted
```

The CURRENT prefix is the highest version. Every place that knows the prefix reads this file;
none keeps its own copy. Places today (re-read each at the pinned revision):
`.agent-jobs.zsh:297-331` (`_agent_job_id_mint`, hard-codes `id=jb-`),
`.agent-jobs.zsh:2046-2062` (id resolution: `*/jb-*`, `jb-????`),
`bin/job-ids` (docstring lines 2-12, its `resolve`), `bin/prob-tree:198` and
`:222-224` (`job_id_of`, regex `\bjb-[a-z0-9]{4}\b`). Grep for every other
`jb-` in code, tests and `docs/` and disposition each hit (code reads the list;
history in reports stays as written).

- Minting produces `t-` plus four characters, collision-checked as today.
- Reading accepts every listed prefix, with or without `HOST/`.
- A file read at shell startup must not slow `.agent-jobs.zsh` noticeably: read it
  once per call to the mint or resolve function, not per line.

### 2. `prob-tree` reads both stack formats

Per root, by a `- Format: N` line in the root's field block; absent means 1.

- **Format 1 (today):** `Session:` is the conversation uuid; an optional `job:` line
  holds the id.
- **Format 2:** `Session:` is the session id (`t-xxxx`, optionally `HOST/t-xxxx`);
  `Conversation:` lists the conversation uuids, comma separated, newest last; there is
  no `job:` line. `Resume:` is unchanged.
- An unknown `Format:` value is shown as-is with a one-line warning on stderr, not
  guessed (guardrail 6). Parse once at the boundary into one record
  (`session_id`, `conversations`) that the rest of the code uses.
- `bin/prob-tree:180` and `:427` compare the calling session's uuid with `Session:`.
  In format 2 compare against the `Conversation:` list instead.
- The id lookup (`bin/prob-tree:215-226`, `421-426`) works for either source of the id.
- The root heading `### <agent>-<uuid8> · <task>` is NOT parsed differently; how format-2
  roots are named is undecided.

### 3. `bin/prob-format-migrate`, dry run by default

```
bin/prob-format-migrate STACKFILE [--apply]
```

Turns the format-1 roots of one stack file into format 2, only for roots that have a
`job:` line (they have an id). Per root it prints what it would do: add
`- Format: 2`, replace `Session: <uuid>` with `Session: <id>` and add
`Conversation: <uuid>`, delete the `job:` line. A root without a `job:` line is listed as
"no id; not converted" and left alone (giving it an id is `agent-assign-ids`, which is
NOT run here). A root already at format 2 is left alone. Everything outside the root
field blocks (entries, resolved, closed sessions) is byte-identical. `--apply` rewrites
the file; without it nothing is written. Exit 0 when it converted or had nothing to do,
2 on a usage error or an unreadable file.

## Ground rules

- **Never touch live state.** Do not run `agent-assign-ids`, `job-rename`,
  `bin/prob-format-migrate`, or any test against `~/.local/share/agent-jobs`, the user's tmux
  server, or any file under `~/Repos/ds/central-command`. Tests use a scratch `HOME`,
  `XDG_*`, registry and a private tmux server, as `tests/jobs/claude-smoke.zsh` does.
  The coordinator runs any live step later; an executor needing one stops.
- The commands keep their names (`job-ids`, `job-*`, `agent-*`); only prefixes, formats
  and prose in the touched files change. Do not rename functions, files or `logs/<task>.job`.
- Do not edit `claude/` (the skill submodule), `docs/MODULE_EXTRACTION_PLAN.md`, other
  stages' files, or `~/Repos/ds/central-command`.
- Guardrails 3 and 6: measured facts, and a value you cannot parse is reported, not guessed.
- No `--no-verify`. Commits are signed; never bypass signing.

## Allowed files

- `bin/job-id-prefixes` (new)
- `bin/prob-format-migrate` (new)
- `bin/job-ids`, `bin/prob-tree`, `.agent-jobs.zsh`
- `tests/prob/job-line-smoke.sh` (keep its cases; add `t-` variants)
- `tests/prob/format2-smoke.sh` (new)
- `tests/jobs/claude-smoke.zsh` (only the id-shape assertions near lines 1058 and 1293,
  and those two that follow the id through a relaunch)
- `docs/stages/stage-39-REPORT.md`

## Enumerated tests

1. `_agent_job_id_mint` prints `t-` plus four `[a-z0-9]`, never `jb-`, and never an id
   already taken (use a fixture registry holding the id it would otherwise pick, as the
   existing collision test does if there is one).
2. `bin/job-ids resolve` accepts `t-xxxx`, `HOST/t-xxxx` and legacy `jb-xxxx`; a
   `HOST/` of another machine is refused with the same message as today.
3. `prob-tree` shows the current name for a `job: t-aaaa` root and for a legacy
   `job: jb-aaaa` root (the existing `job-line-smoke.sh` cases still pass unchanged).
4. A format-2 root (`Format: 2`, `Session: t-aaaa`, `Conversation: <uuid>`) shows the same
   current name as the format-1 root with the same id; its "(this session)" marker
   follows the `Conversation:` uuid.
5. An unknown `Format: 9` root is shown and warns on stderr; the rest of the file still renders.
6. Two format-2 roots, one with two conversation uuids: both uuids match "this session".
7. `prob-format-migrate` dry run on a fixture with one root with `job:`, one without, one
   already format 2: prints three distinct lines, writes nothing (checksum before and after).
8. `--apply` on a copy: only the convertible root changed; a diff of the rest of the file is
   empty; running `--apply` again changes nothing (idempotent); `prob-tree` renders the
   converted file with the same name for that root as before.
9. A root without a `job:` line stays format 1 after `--apply`.
10. No live state touched: record `find` and a checksum of `~/.local/share/agent-jobs` and
    `docs/problem-stack/` before and after the whole test run; identical.
11. The existing `tests/jobs/hibernate-smoke.zsh`, `tests/prob/job-line-smoke.sh` and
    `claude-smoke.zsh` results do not worsen (see the baseline below).

## Definition of Done

Run each at the pinned revision FIRST and record the baseline:

- `make check` exits 0.
- `zsh tests/jobs/hibernate-smoke.zsh` (baseline expected 45/45).
- `sh tests/prob/job-line-smoke.sh` exits 0.
- `zsh tests/jobs/claude-smoke.zsh`: record pass, fail and skip counts AND the list of failing
  assertions. The coordinator measured 160/188 with 5 skipped and a fixed failure list on
  unmodified `main` on 2026-12-04; measure it yourself, do not copy it. After the change the
  failure list must be identical or shorter, and the assertions you edited must pass.
- `make check-shellcheck` exits 0 for the new and changed shell files, or the report says
  which part of its scope excludes them.
- `python3 -m py_compile bin/prob-tree bin/job-ids bin/prob-format-migrate` exits 0.
- The new tests exit 0, and each new assertion was seen failing before the change (record how).
- Commit message, exactly: `feat(jobs): mint t- ids, read both id prefixes and both stack formats, add prob-format-migrate`

## Report (`docs/stages/stage-39-REPORT.md`)

Exact commands and output, versions, the baseline numbers and the failing-assertion lists
before and after, every `jb-` hit and what you did with it, every deviation, open questions.
Include what remains for the later stages: the skill text and central-command README
(`Format: 2` writers), `agent-assign-ids` on live sessions, and the converter on live files.

## Blocked protocol

If a gate cannot be run, or a case is unclear, or a live step seems needed: stop, write the
report with `Status: BLOCKED`, what you tried and what you need. Commit only the report.
