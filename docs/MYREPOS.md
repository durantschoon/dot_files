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

## The `mr-*` helpers moved to zefr

`mr-help`, `mr-brief`, `mr-all` and the `mr -d DIR...` wrapper, `mr-agents`,
`mr-push-ahead` (with push-recovery and the unattended private push),
`mr-hygiene`, `mr-register` / `mr-register-worktree` and `mr-deregister` are
documented in zefr's `docs/MYREPOS.md` (moved there on 2026-12-21; the last
dot_files commit with the full text is 3578a8e). This page keeps what belongs
to this repo: the repo lists themselves and `mr-clone`, which stays here because
it is how a bare machine gets zefr.

## Daily use

```sh
mr ls                  # which repos are in scope from here
mr status              # dirty / ahead / behind, one block per repo
mr -j4 update          # git pull everywhere, four repos at a time
mr push                # git push everywhere
mr --force checkout    # fresh machine: clone every listed repo that is missing
```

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

- **Only this host:** a section in `~/.mrconfig.local`, which is also
  merged in and git never sees (zefr's `mr-register` writes it there).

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
