# Handoff: the `agent-save` skill, and shelving sankeyfin

Written 2026-11-30 by a Claude Code session that started in
`~/Repos/si/sankeyfin` on the Mac mini (minius) on 2026-11-21.

## What we did (2026-11-21 .. 11-30)

| Where | Change | Commit / location |
| --- | --- | --- |
| sankeyfin | Ran `just tour-smoke` on the Mac (no stage was pending; fr-b7sm was the only Mac-only item). fr-b7sm closed as resolved; new row fr-r2bk (hands-on Back click dropped 22->21, 1 of 2 runs, P2) | `aa0461c` on sankeyfin `main` |
| sankeyfin | Pushed the three local-only `archive/*` tags | origin tags |
| `~/Repos/AGENTS/SAVED/sankeyfin-workpapers-2026-11-24/` | Copied sankeyfin's private, local-only `workpapers/` repo (HEAD `e711716`, verified with `diff -rq` + `git fsck`), with `SAVED-FROM.md` naming the repo URL and commits. The original is still in the checkout. | not in any repo, never push it |
| `~/Repos/llm` -> `~/Repos/AGENTS`, `SAVE/` -> `SAVED/` | Renamed by the user. References updated in `claude/CLAUDE.md`, `~/Repos/AGENTS.md`, `~/Repos/CLAUDE.md` (byte-identical copies, not in git) and sankeyfin's Claude memory | `461886f` (submodule bump); see `docs/language.md` |
| `~/.claude/CLAUDE.md` | Now a symlink to `~/dot_files/claude/CLAUDE.md` on minius (before, it was a stale copy without the Home Directory rules). Backup of the old file was in that session's scratchpad. | by hand |
| `Makefile` | `setup-non-guix-links` now links `~/.claude/CLAUDE.md` (Guix Home already copied it, see `home/common.scm`) | `0e7bb54` |
| `.shared.zshenv` | Use gpg-agent's SSH socket when macOS launchd has preset its own; fixed `ssh_askpass ... Permission denied (publickey)` on push from tmux/launchd sessions | `d3d3e2a`; `docs/GPG.md` Troubleshooting |

## Next work

### 1. Build the `agent-save` skill

Name chosen with the user: **`agent-save`** (they standardized on "agent"
over "LLM"). It belongs in `claude/skills/agent-save/SKILL.md` (submodule),
so it deploys like the other skills (Guix: `%claude-skill-entries`;
Gemini: `setup-gemini-links`). Use the skill-creator skill to write it.

What it does, in order (all learned from the sankeyfin save):

1. **Destination:** `~/Repos/AGENTS/SAVED/<repo>-<what>-<YYYY-MM-DD>/`.
   Copy, do not move: `cp -Rp` (keeps modes, times, symlinks). The person
   deletes the source, never the skill.
2. **Write `SAVED-FROM.md` beside the copy**, not inside it (writing inside
   a nested git repo dirties it). Required fields:
   - repo name, a **web URL** and the clone URL (`git remote get-url origin`;
     turn `git@host:org/repo.git` into `https://host/org/repo`);
   - branch and the **commit the files went with**. If the files are
     committed, that commit. If they are gitignored or uncommitted, the HEAD
     they sat beside, said in words ("not in this commit; the repo state
     beside them"), plus whether the tree was clean. If no exact hash is
     known, a dated statement is acceptable.
   - path inside the repo, host name, absolute source path;
   - for a nested repo: its own HEAD and clean/dirty state;
   - the rules (e.g. never push private material) and a restore command.
   Reference example: `~/Repos/AGENTS/SAVED/sankeyfin-workpapers-2026-11-24/SAVED-FROM.md`.
3. **Verify:** `diff -rq src dst` (note dangling symlinks and `.git/index`
   as expected differences), and `git fsck` + matching `rev-parse HEAD` when
   the copy is a repo.
4. **Report** the path, both hashes, and what still lives only locally.

Also worth folding in, from the shelving audit that preceded the save:
before a checkout is deleted, check unpushed branches
(`git rev-list --count <b> --not --remotes=origin`), tags missing on origin,
stashes, dirty worktrees under `.claude/worktrees/`, gitignored
directories with no remote (like `workpapers/`), launchd jobs whose root is
the checkout (`logs/*.job`, `launchctl list | grep local.job.<repo>`), and
container sessions that mount the same path.

After writing it: commit in `claude/`, `make claude-publish`, bump the
pointer in dot_files, and add a row to `docs/language.md` only if a name
changes.

### 2. Finish shelving `~/Repos/si/sankeyfin` (the user does the delete)

Everything that matters is on `origin` (`main` at `aa0461c` or later, all
tags) or in `SAVED/`. Remaining steps:

1. `launchctl bootout gui/$(id -u)/local.job.sankeyfin.claude-on-mac4`
   (the session ran in this job; do it after leaving it).
2. Stop anything in the OrbStack container using `/root/Repos/si/sankeyfin`
   (same directory over virtiofs; `logs/fable1.job` was a container job).
3. Delete the directory. sankeyfin's Claude memory lives in
   `~/.claude/projects/-Users-durant-Repos-si-sankeyfin/` and survives; it
   records where `workpapers/` was saved.

### 3. Small checks

- Open a new tmux window on minius and run `echo $SSH_AUTH_SOCK`: it should
  print `~/.gnupg/S.gpg-agent.ssh`, not `/var/run/com.apple.launchd...`.
- The `~/Repos/llm` sweep covered dot_files, `~/.claude`, `~/Repos/*.md`,
  and `CLAUDE.md`/`AGENTS.md` one and two levels under `~/Repos`. Other
  repos' docs and scripts were not searched:
  `grep -rIn --exclude-dir=.git 'Repos/llm' ~/Repos` would find any left.
- When sankeyfin is picked up again: fr-r2bk (P2) is the open tour-smoke
  item from this run; fr-m3rp is its neighbor.
