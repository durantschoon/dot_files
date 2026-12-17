# myrepos (`mr`)

`mr` is Joey Hess's "run one git command in all my repos" tool. It is a
sibling of [moreutils](./MOREUTILS.md) (same author, easy to confuse), but a
separate package: `myrepos` on Guix and apt, `mr` in Homebrew. It is
installed on every platform this repo sets up:

| host      | how                                                     |
|-----------|---------------------------------------------------------|
| Guix Home | `"myrepos"` in `%base-packages`, `home/common.scm`      |
| apt       | the `apt-get install ... myrepos` line in `setup-non-guix-links` |
| macOS     | `brew install mr` in `setup-non-guix-links`                     |

The config, `~/.mrconfig`, is the committed `.mrconfig` at the repo root,
deployed by Guix Home (`home/common.scm`) or symlinked by `make setup-non-guix-links`.

## Daily use

`mr-help` prints a one-screen version of this document, with the
`mr-brief` legend in colour.

```sh
mr ls                  # which repos are in scope from here
mr status              # dirty / ahead / behind, one block per repo
mr -j4 update          # git pull everywhere, four repos at a time
mr push                # git push everywhere
mr --force checkout    # fresh machine: clone every listed repo that is missing
```

### Scope: where you stand, after resolving symlinks

`mr` acts on the repos at or below the current directory. From `~` that is
everything in the list that really lives under `~`; from inside a repo it is
that repo alone. It resolves symlinks before deciding, which matters when a
`~/<name>` entry is a symlink onto an external volume: from `~` that repo is
out of scope and `mr status` quietly leaves it out. Two ways around that:

```sh
mr -d ~/<name> status      # one repo, by path
mr-all status              # .aliases: mr -d /  -- every repo, wherever it resolves
```

`mr-all` is the one to reach for when the point is "all of them".

The shared shell wrapper accepts several space-separated directories after a
**leading** `-d` (or `--directory`):

```sh
mr -d ~/dot_files ~/Repos/ds/central-command status
mr -d ~/dot_files ~/Repos/ds/central-command -j4 update
```

It runs the action once per directory, continues if one fails, and returns
failure if any run fails. Each directory includes registered repositories
below it; avoid overlapping directories if you want each repo visited once.
Quote paths containing spaces. Additional directories must either exist or
contain a slash (use `./new-repo` for a repo not yet checked out).

The first non-directory word or option ends the directory list. If the action
is also the name of a local directory, separate it explicitly:

```sh
mr -d ~/dot_files ~/Repos/ds/central-command -- status
```

Options for mr go after the directory list; action arguments remain untouched.
Other invocation forms pass through unchanged. This extension is loaded from
`.aliases` on native and Guix shells; `command mr` invokes the original tool.

### `mr-brief`: the whole estate on one screen

`mr status` prints full `git status` per repo, which is a lot across fifty
of them. `mr-brief` runs the custom `brief` action from `.mrconfig` and
prints one line per repo that has anything to report, nothing for the clean
ones:

```
Repos/ds/embodied-tamp                     main                 ^ 0 v 0  M10 ? 2 S 0
Repos/ds/wedgeGA-symbols                   main                 ^ - v -  M 0 ? 0 S 0
Repos/ds/gafro-benchmarks                  docs/design-improve~ ^ 4 v 0  M 1 ? 0 S 0
~lumes/External/Shared/some-long-repo-name main                 ^ 1 v 0  M 3 ? 1 S 0
dot_files                                  main                 ^ 0 v 0  M 3 ? 0 S 2
```

Columns: repo, branch, commits ahead `^` (green) and behind `v` (red) of
upstream, `-` (yellow) when there is no upstream, which is itself worth a
line; then `M` modified tracked files (yellow), `?` untracked (magenta),
`S` stashes (blue). Zero counts are dimmed. Long branch names are cut to 19
characters plus `~`; long repo paths are cut from the left, keeping the
name, so a repo on an external volume shows the tail of its resolved path.

Those columns see only the superproject, where an unpushed submodule shows
up as nothing more than `M 1` (its moved pointer). So a trailing
`sub path^N` names each submodule (recursively) whose HEAD has N commits on
no remote, as of the last fetch; push inside that submodule. It counts
"on no remote" rather than "ahead of upstream" so a detached submodule HEAD
still counts. `mr-push-ahead` will push these submodules as well.

Colour appears only when stdout is a terminal, so `mr-brief | grep ...`
stays plain. `-m` also drops mr's closing "finished" line; plain
`mr -m brief` keeps mr's own header line per repo and no colour.

### Absent repos are skipped

`[DEFAULT]` sets `skip = lazy`, mr's built-in "skip unless the directory
exists". A listed repo that is not cloned on this host is silently skipped
by every action, `checkout` included, so the shared list can name repos that
only some hosts carry. Without it, `mr update` would clone every absent
repo and `mr status` would count each one as a failure.

To bring a new host up: clone `dot_files` by hand (that is where the config
comes from), run `make setup-non-guix-links` or `make apply-guix-packages`, initialize the
private submodule so its repo list is included, then run `mr` with an explicit
scope:

```sh
git -C ~/dot_files submodule update --init private
mr -d ~/Repos/enveloped --force ls        # should list ENVELOPE_MAIN and eGIPS
mr -d ~/Repos/enveloped --force checkout  # create the envelope clone and worktrees
```

`mr -d ~ --force checkout` covers every configured repo under the home
directory; running `mr --force checkout` from inside `~/dot_files` only covers
that repo. `mr -d <path> --force checkout` selects one directory tree.
The private repo list creates `~/Repos/enveloped/eGIPS` as an envelope
worktree, but its `GIPS` Radicle submodule needs a separate initialization:

```sh
make setup-radicle
git -C ~/Repos/enveloped/eGIPS submodule update --init GIPS
```

Run the Radicle setup before initializing `GIPS`, since its `rad://` remote
needs the helper and node. On a small disk, use `mr-clone NAME` or selected
`mr` directories instead of checking out every configured repo.

### `mr-agents`: agents and their tasks, with an editable Org table

`mr-brief` shows Git state. `mr-agents` separately groups all locally known
agents by repo: live tmux agent sessions plus the persistent agent registry,
so a registered agent is still visible when its session disappears. Git
worktree sessions group under their parent repo; their checkout is shown.
The former `mr-brief-deluxe` command and single repo headline are retired.

```sh
mr-agents                          # grouped activity summary
mr-agents --repo ~/Repos/ds/central-command
mr-agents --refresh                # create/update the editable Org file
mr-agents --org                    # print the table
mr-agents --csv                    # optional spreadsheet export
emacs ~/.local/state/agent-jobs/agents.org
```

The file defaults to `$XDG_STATE_HOME/agent-jobs/agents.org` (or
`~/.local/state/agent-jobs/agents.org`). Override it with `MR_AGENTS_FILE`
for both the view and recovery commands; `--file` overrides one invocation.
Your editable columns are `desired_state` (`ACTIVE` or `PAUSED`) and `notes`.
Save the file in Emacs before refreshing. The scripts refresh observed state,
checkout and task headlines while preserving those two columns and prose
outside the marked table. New agents get `ACTIVE`. Rows you added, or agents
no longer registered, are retained as `UNTRACKED`; rows from another host are
`UNOBSERVED`, since this command does not survey remote hosts.

`PAUSED` is a recovery intent, separate from observed `RUNNING`, `STOPPED`,
or `MISSING`. It does not terminate a running session. `agent-relaunch`
(and `claude-relaunch`, `codex-relaunch`, `agy-relaunch`, `herdr-revive`)
skips paused sessions; malformed controls block recovery of missing sessions.
Direct `agent-run` and existing macOS login LaunchAgents are independent
launch paths and do not consult this file. No automatic restarts are added.

Each headline comes from that task's own `logs/TASK.notes.md`, or its recap's
`Current Subtask`. Another task's headline is never substituted. Edit it with
`job-note TASK` in the indicated checkout. Headline age uses the source file's
modification time; the summary flags `STALE` after 24 hours by default
(`--stale-hours` changes this). Running means an agent command is visible in a
live tmux pane; it does not imply that the agent is progressing or unblocked.
Bare agents outside tmux are covered by `tmux-hygiene --agents`, not this view.

The existing homebase timer refreshes the Org file every tick (10 minutes),
on the designated homebase only. It preserves your controls and notes. If
Emacs saves while a refresh is running, the refresh checks the file for a
change before replacing it and refuses detected concurrent edits. Malformed
Org rows are reported rather than discarded. Keep column names and the
`MR-AGENTS` table markers intact; escape literal table pipes as `\vert{}`.
An Emacs edit lock blocks refresh while you have unsaved edits. Save or close
the buffer to let the next tick refresh it; use `auto-revert-mode` to reload
external updates when the buffer is unmodified.

Further hygiene can report missing agents, stale/missing headlines, sessions
waiting for input, repeated crashes, and completed tasks awaiting review.
Before adding automatic recovery, add a completed/retired state and restart
backoff; `ACTIVE` alone is not evidence that an old task should run forever.

### `mr-push-ahead`: push only what is ahead

`mr push` runs `git push` in every repo, which is noisy and fails in repos
that have no upstream or whose origin is someone else's. `mr-push-ahead`
runs the custom `pushahead` action: repos whose branch is ahead of upstream
(the `^N` column of `mr-brief`) get a `git push`; the rest exit quietly and
`-m` hides them.

What it does before the push depends on the remote, after a `git fetch`:

| Remote | Your unpushed commits | Action |
| --- | --- | --- |
| nothing new | any | push, no pull |
| has new commits | linear | rebase onto the remote, then push |
| has new commits | include a merge | merge the remote in, then push |

It used to run `git pull --rebase --autostash` every time. With a merge among
the unpushed commits that rebases even when the remote has nothing new: git
flattens the merge and replays every commit it brought in. On 2026-12-05 that
left two envelope checkouts stopped at pick 11 of 72 after a "Merge main into
<branch>".

A repo is never left half-done, and nothing is skipped silently:

- A rebase or merge that stops (a conflict, or a commit that cannot be signed)
  is aborted at once. The branch and your uncommitted changes are back as
  they were, and nothing is pushed.
- If your uncommitted changes do not re-apply after a rebase, git exits 0 and
  leaves conflict markers. Nothing is pushed until `git status` is clean of
  unresolved files; the changes are also in `git stash list`.
- A repo already in the middle of a rebase, merge or cherry-pick is reported
  on every run, and left alone. Before this it was skipped, because such a
  repo has no upstream to compare with.
- A refused push is tried once more, only if the remote moved in the meantime.
- A submodule that fails stops the action before the superproject is pushed.

Each failure is printed as `pushahead: <repo>: <what happened>` and appended
to `${XDG_STATE_HOME:-~/.local/state}/mr-push-ahead/failures.tsv` (time, repo,
branch, step, message, commit; the steps are `stuck`, `upstream`, `fetch`,
`rebase`, `merge`, `unmerged`, `push`, and from the unattended run `diverged`
and `submodule`). A failure is not appended again while the repo's branch,
step and commit are those of its last line. Tests: `make check-mr-tests`.

```sh
mr-push-ahead --dry-run    # which repos would push, and what (fetches; changes no branch)
mr-push-ahead              # do it
```

Arguments pass straight to `git push`.

#### When a rebase or merge stops: the recovery job

A stopped rebase or merge is undone, so the repo is safe and still unpushed.
At the end of a run (not a dry run) `mr-push-ahead` calls
`push-recovery start`, which opens one agent job per such repo:

- a tmux session `push-recovery-<repo>` you can attach to, running Claude
  Code in a temporary worktree under `~/Repos/AGENTS/push-recovery/worktrees/`
  on a temporary branch at your unpushed tip. The checkout itself is not
  touched, so other sessions there are not disturbed;
- the agent merges the remote in (never a rebase, so the checkout can
  fast-forward to the result), resolves the conflicts, runs the repo's quick
  checks, and pushes only a fast-forward. It never forces, skips hooks or
  skips signing. Afterwards the checkout is behind the remote and a `git pull`
  brings it forward;
- one record per attempt, `~/Repos/AGENTS/push-recovery/<date>-<time>-<repo>.md`:
  the state found, each command, each conflict and how it was resolved, and a
  last line `Outcome: FIXED ...` or `Outcome: BLOCKED ...`;
- when it cannot finish, or writes no outcome within the time limit (60
  minutes), you get a Herdr notification and a loose end
  `**Push blocked (<repo>):**` with the question, and the agent waits in its
  session. A later success removes the loose end.

A repo is tried once per commit. Rows from the unattended run (`diverged`,
`submodule`) start no job: run `mr-push-ahead` for those. A repo Claude Code
has never been opened in shows its folder-trust question first, and the job
waits there for you.

```sh
push-recovery ls                       # attempts and outcomes, newest first
tmux attach -t push-recovery-<repo>    # watch or answer the agent
PUSH_RECOVERY=0 mr-push-ahead          # push without starting jobs
```

Knobs and the agent's full instructions: `push-recovery --help`,
`push-recovery prompt RECORD`. Tests: `make check-mr-tests`.

#### The unattended run: private repos, every ten minutes

Private repos are pushed after every commit (decided 2026-12-05). Agents do
that as they commit; `homebase tick` sends what was left, by running
`MR_PUSHAHEAD_UNATTENDED=1 mr -d / -m pushahead` on the homebase. In that
mode the action is narrower than `mr-push-ahead`:

| Case | Unattended run |
| --- | --- |
| repo not a section of `private/mrconfig` (every public repo, `~/.mrconfig.local`) | not looked at |
| ahead, remote has nothing new | pushed |
| ahead, remote has new commits | left as it is; recorded as `diverged` |
| a submodule marked private has unpushed commits | pushed, then the superproject |
| a submodule that is not marked has unpushed commits | neither it nor the superproject is pushed; recorded as `submodule` |
| branch with no upstream | left alone |

It never rebases or merges, because a rebase in a checkout an agent is
editing would move files under it. Run `mr-push-ahead` yourself for the
recorded repos.

**Submodules** (the project inside each envelope) are on neither mr list, so
each one says for itself whether its remote is private, in its own git config
(decided 2026-12-05):

```sh
git -C ~/Repos/enveloped/eLIM/LIM config --local pushahead.private true
pushahead-private ls                 # parent, submodule, what the host says, the key
pushahead-private sync [--dry-run]   # set the key where private, clear it where public
```

- `bin/pushahead-private` asks the host: Bitbucket is private, GitHub answers
  through `gh api`, and anything else (Radicle, a failed `gh`) is unknown and
  is neither marked nor cleared. Set the key by hand where you know better; an
  explicit `false` is kept.
- The key lives in the clone, not in the repo's history. Run
  `pushahead-private sync` once on each machine, and again after a repo
  changes visibility. `pushahead-private ls` exits 1 while a marked
  submodule's remote is public.
- The action reads the key with `--local` and only in the submodule, so a
  setting in `~/.gitconfig` or in the parent marks nothing.
- When one submodule is marked and another is not, the marked one is pushed
  and the superproject still waits for the other.

`homebase tick` writes a line to its log only when the
outcome changed, keeps the output in `~/.local/state/homebase/push-private.out`,
and `HOMEBASE_PUSH_PRIVATE=0` turns the job off. Tests: `make check-homebase`.

**Radicle repos** (origin is `rad://...`, e.g. the `GIPS` submodule of
`Repos/enveloped/eGIPS`) go through the same action, with two differences:

- before the fetch, `rad sync --fetch rad:<RID>` brings the peers'
  refs into `~/.radicle/storage`, which is all `git fetch` from a `rad://`
  remote ever reads. The RID is passed explicitly because bare `rad sync`
  looks for a remote *named* `rad` and fails ("Current directory is not a
  Radicle repository") when the Radicle remote is `origin`.
- `--dry-run` only reports the commit count: `git-remote-rad` does not
  support dry runs.

The push is a plain `git push`; it needs `radicle-node` running to announce
it to the seeds. Every machine gets the tools: `make install-radicle` (Homebrew
on macOS, the official installer into `~/.local/bin` on native Linux, and the
`radicle` Guix Home layer on Guix). `make setup-radicle` configures and starts
the node: as a LaunchAgent on macOS (`com.durantschoon.radicle-node`), a
systemd user service on native Linux (`radicle-node.service`), and a Shepherd
service on Guix hosts. All three survive reboots once `rad auth` has created
the identity (once per machine, interactively). `make setup-radicle` also
installs missing tools and runs `rad auth` when the identity is missing.
`make check-radicle` (also part of `make check`) only reads: it checks rad,
`git-remote-rad`, the identity, the service and the node, and changes nothing.
Every new zsh prints a one-line warning while the node is down
(`RADICLE_WARN=0` silences it).

**Not on orb-guix.** The OrbStack container runs no Radicle; minius, the Mac
hosting it, does all of it. There the Guix Home `radicle` layer is inactive
(`%orb-guix-session` sets `radicle? #f`), so neither the tools nor a
`radicle-node` service are deployed, and `install-radicle`, `setup-radicle`
and `check-radicle` each print one "skipped on orb-guix" line and succeed
(`RADICLE_SKIP` in the Makefile). Fetch and push `rad://` remotes from minius.

For a protected identity key, `make setup-radicle` offers an interactive
choice: save the passphrase in `~/.radicle/keys/radicle.passphrase` (mode 600)
for unattended startup, remove the key passphrase, or stop. The service reads
the file at startup. On Guix Home, the first saved passphrase triggers
`make apply-guix-packages` so Shepherd receives the new wrapper. Run it in a terminal so it
can prompt; without a terminal it stops with that instruction instead of
hanging.

### `mr-hygiene`: zero-token repository hygiene tracking

`mr-hygiene` walks every configured repo in under a second (standard library
Python only; zero LLM tokens) and inspects stashes (`S > 0`), dirty worktrees,
and branch drift. It persists historical state to a local SQLite database
(`~/.config/repo-hygiene/hygiene.db`), updates `media-announce/docs/REPO-HYGIENE.md`,
and hands its checklist items to `media-announce/docs/LOOSE-ENDS.md` through
that repo's queue (`logs/loose-ends-queue/`, contract in its
`docs/LOOSE-ENDS-WRITERS.md`); it never edits the file itself.

```sh
mr-hygiene             # scan all repos, update DB & reports, print summary
mr-hygiene --verbose   # show detailed stash diffstat in terminal
mr-hygiene --quiet     # silent run for launchd/cron timers
mr-hygiene --worktrees # classify abandoned worktrees now, instead of once a day
```

Once a day (stamp `~/.config/repo-hygiene/worktrees.last`) the same run also
lists abandoned linked worktrees, including submodule worktrees, and writes
the section into `REPO-HYGIENE.md`. It never deletes anything. A clean
worktree whose branch is already in its landing branch is "safe"; one that
landed only as an equivalent patch needs `git branch -D`; a dirty or
unlanded worktree idle at least 3 days needs a look. Live envelope
checkouts (`~/Repos/enveloped/e*`) and each repo's main worktree are
skipped. The one-line count goes to `LOOSE-ENDS.md` through the same queue.
Fetch failures are named in the section; the classification then uses the
refs already on disk.

Every full run also names envelope checkouts (`~/Repos/enveloped/e*`) that
no mr config lists, so `mr-brief` never looks at them: nothing registers a
new one automatically. The report holds the sections to paste into
`dot_files/private/mrconfig`, and a one-line item goes to `LOOSE-ENDS.md`.
An entry in this host's `~/.mrconfig.local` counts as listed here.

It runs unattended on the **homebase** only -- the one machine where the
agents live. `bin/homebase` owns that: a 10-minute timer (shepherd
`homebase-tick` from the Guix Home `homebase` layer; a LaunchAgent on macOS)
runs `homebase tick`, which does nothing unless `homebase on` was said on
this machine, and otherwise runs media-announce's autosave, drains its
loose-ends queue, refreshes the `mr-agents` table and, hourly, runs
`mr-hygiene --quiet`.

**Periodic drains belong to the tick**, not to `mr-hygiene`: a drain should not
wait an hour or depend on a repo scan succeeding. (`mr-hygiene` still drains
right after filing its own items.) Calendar events are not drained by the tick;
`make calendar-drain` runs on the Mac, which holds the credential.
`make check-homebase` tests the drain step.

```sh
homebase               # status: is this the homebase, timer, last runs
homebase on            # make this machine the homebase (runs one tick now)
homebase off           # stop the jobs here
```

`agent-stash-all` turns the homebase off on the machine it leaves and
`agent-stash-pop` turns it on where it lands, so moving the agents moves the
jobs (`--keep-homebase` for a stash that is only a backup).

**Run `mr checkout` from `~`.** `mr` also reads the nearest `.mrconfig` at or
above the current directory and resolves section names against that file's
directory. Inside `~/dot_files` that is the repo's own `.mrconfig`, so
`mr --force checkout` clones everything under `~/dot_files/Repos` and
`~/dot_files/dot_files`. The `mr` function in `mr.zsh` (sourced from `.aliases`) refuses a checkout
there and says so (`MR_CHECKOUT_ANYWHERE=1` overrides; tests in
`tests/mr/multiple-directories.py`).

### `mr-clone`: a configured repo, cloned anywhere

`mr --force checkout` clones a repo only to the path its section names.
`bin/mr-clone` looks the repo up by name in the same config (`~/.mrconfig`
and everything its `include` lines print) and clones it where you are:

```sh
mr-clone media-announce              # ./media-announce
mr-clone media-announce scratch/ma   # into scratch/ma
mr-clone media-announce --depth 1    # other options go to git clone
mr-clone GIPS                        # an envelope worktree, by branch: git clone -b GIPS <envelope url> GIPS
mr-clone --canonical media-announce  # to ~/Repos/ds/central-command, like mr checkout
mr-clone -n NAME                     # print the git command only
mr-clone --list                      # every name and URL
```

A name shared by two sections is given as its section path
(`mr-clone Repos/ds/x`). Names missing from the mr config are looked up in
`[repositories]` of `~/.config/envelope/known_repos.toml`, if that exists.

## Adding a repo

dot_files is a public repository, so the list is split in three, and the
public `.mrconfig` merges the other two at run time through its `include`
line. Same syntax everywhere: section names are relative to `~` (the
config's directory) and the `checkout` line is what a new machine runs to
clone it.

- **Public repo, every machine:** a section in `dot_files/.mrconfig`.

  ```ini
  [src/thing]
  checkout = git clone 'git@github.com:durantschoon/thing.git' 'thing'
  ```

- **Private repo, every machine:** the same section, in
  `dot_files/private/mrconfig`. Private remotes, private forks, repos with
  no remote yet, and anything whose name alone says too much go here. That
  directory is the private submodule `dot_files-private`, like
  `espanso/private`; `make submodule-update` checks it out on a new host,
  and it has its own commits and pushes.

- **Only this host:** register it into `~/.mrconfig.local`, which is also
  merged in and git never sees:

  ```sh
  cd ~/src/scratch-thing
  mr-register            # mr.zsh: mr -c ~/.mrconfig.local register
  ```

**A git worktree** (the `e<branch>` directories under `~/Repos/enveloped`) is
a different case: stock `mr register` writes a second full `git clone` of the
repo, and a new host would get that instead of a worktree. `mr-register` sees
a linked worktree and writes the line that rebuilds it off the primary
checkout (`bin/mr-register-worktree`, tests in
`tests/mr/register-worktree.py`). The `git worktree add` in that line is
`bin/mr-worktree-add`, which also copes with a target directory that already
holds files, such as the `logs/<name>.task` an agent rooted there writes before
the worktree exists: it sets them aside, adds the worktree, and moves each back
unless the worktree has a file of that name (those stay in
`<dir>.collision-<stamp>/`, named on stderr). It never deletes or overwrites,
fetches a branch that exists only on the remote, and does nothing for a path
that is already the primary's worktree (tests in `tests/mr/worktree-add.py`).
`mr checkout` skips any target directory that exists, even one holding only an
agent's `logs/`, so the line is also written as `update` (the helper, then
`git pull`, which a defined update replaces): run `mr update` on that
directory (`mr -d <dir> update`, or `mr-all update`) to turn it into the
worktree. Re-running `mr-register` upgrades a section that has only the old
checkout line. When the primary checkout is listed in
`private/mrconfig` the worktree is written there too, so every machine
rebuilds it (commit and push that submodule); `--local` keeps it host-only.
It replaces a wrong `git clone` entry from an earlier plain `mr register`
(and removes the stale copy from `~/.mrconfig.local`), and refuses a directory
that is a separate full clone of the primary's remote.

Do not run a bare `mr register`. It appends to `~/.mrconfig`, which under
Guix Home is a read-only store symlink (it fails) and on native hosts is the
repo file itself (it edits your dotfiles behind your back).

## Removing a repo: `mr-deregister`

mr has `register` but no way back. `mr-deregister` takes a repo's section out
of whichever of the three files lists it, after `git safe-to-delete` has
checked that nothing exists only in its folder (unpushed commits on any
branch, stashes, local-only branches and tags, ignored and uncommitted files,
submodules). It is a dry run until `--yes`:

```bash
mr-deregister old-thing                  # show the lines it would remove, and the check
mr-deregister old-thing --yes            # remove the section
mr-deregister old-thing --delete --yes   # and the folder
```

- Deregistering alone keeps the folder, but a private repo then stops being
  pushed automatically, so an unclean check refuses unless `--force`.
- `--delete` refuses whenever the check is not clean. A git worktree goes
  through `git worktree remove`; a symlink, a submodule or a non-git folder is
  never deleted.
- The private list is committed and pushed in the `dot_files-private`
  submodule (bump it in dot_files afterwards); the public `.mrconfig` is
  committed, not pushed; `~/.mrconfig.local` is never committed.

## Per-repo overrides

Any action can be overridden per section, or for all in `[DEFAULT]`.
`$MR_REPO` is the repo's path. Examples worth knowing:

```ini
[dot_files]
# pull submodules along with the main repo
update = git pull && git submodule update --init --recursive

[src/mirror-only]
# never push this one from mr, even with `mr push`
push = :

[big-data]
# skip on hosts where the disk is not mounted
skip = ! test -d /Volumes/data
```

`skip` is evaluated as a shell test with `$1` set to the action, so
`skip = [ "$1" = push ]` skips only pushes. A per-section `skip` replaces
the `lazy` default from `[DEFAULT]`; combine them with
`skip = lazy || [ "$1" = push ]`.

For a repo with no remote, `.mrconfig`'s `lib` defines `local_only`:
`skip = local_only "$1"` skips it when absent (like `lazy`) and skips the
network verbs, so `mr update` / `mr push` stay quiet while `mr status`,
`mr diff` and `mr log` still cover it.

A repo that resolves onto an external drive (`/Volumes`, `/media`,
`/run/media`, `/mnt`, e.g. `~/Robotics` as a symlink onto the 2TB volume)
is skipped by `offline_volume`, which the default `skip = lazy ||
offline_volume` and `local_only` both call, unless the drive is mounted
**and** readable from this process. Mounted alone is not enough on macOS:
privacy settings can refuse a terminal, or a tmux server started by
launchd, a removable volume, and every git inside then fails with
`getcwd: ... Operation not permitted`. A section with its own `skip =`
must add `|| offline_volume` itself.

## Reference

- `man mr` covers the rest: `-j` parallelism, `-q`, `-i` (interactive on
  failure), `-n`/`--no-recurse`, custom actions in `[DEFAULT]`.
- Homepage: <https://myrepos.branchable.com/>
