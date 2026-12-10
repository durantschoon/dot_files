#!/bin/sh
# Hermetic checks for the `Repo:` line of a problem-stack entry: bin/prob-repo
# (the repo list from the mr config, canonical names, guessing) and bin/prob-tree
# (the [repo] tag, --repo, --by-repo).  Scratch config and stack files only.
set -eu
root=$(CDPATH='' cd -- "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d)
trap 'command rm -rf "$tmp"' EXIT HUP INT TERM
fail() { echo "repo-smoke: $*" >&2; exit 1; }

mkdir -p "$tmp/home/Repos/ds/central-command/.git" "$tmp/home/Repos/ds/central-command/docs/problem-stack" \
         "$tmp/home/Repos/enveloped/efreeplane-customizations" "$tmp/home/Repos/others/freeplane" "$tmp/home/dot_files"
cat > "$tmp/pub.mr" <<'MR'
[DEFAULT]
skip = lazy
[dot_files]
[Repos/ds/central-command]
[Repos/others/freeplane]
MR
cat > "$tmp/priv.mr" <<'MR'
[Repos/enveloped/efreeplane-customizations]
[Repos/ds/central-command]
MR
export PROB_HOME=$tmp/home PROB_MRCONFIGS=$tmp/pub.mr:$tmp/priv.mr PROB_HOST=here HOME=$tmp/home
repo=$root/bin/prob-repo

# list: the sections of both files, DEFAULT left out, no duplicate
[ "$("$repo" list | tr '\n' ' ')" = "dot_files Repos/ds/central-command Repos/others/freeplane Repos/enveloped/efreeplane-customizations " ] \
    || fail "list gave: $("$repo" list | tr '\n' ' ')"

# canon: section, unique basename, ~ path, alias, unknown; anything else fails
[ "$("$repo" canon central-command)" = Repos/ds/central-command ] || fail "basename"
[ "$("$repo" canon Repos/others/freeplane)" = Repos/others/freeplane ] || fail "section"
[ "$("$repo" canon '~/dot_files')" = dot_files ] || fail "~ path"
[ "$("$repo" canon UNKNOWN)" = unknown ] || fail "unknown"
"$repo" canon nope 2>/dev/null && fail "canon accepted a name that is no repo"
# the alias file names a repo that is not in this scratch config: it must not be accepted
"$repo" canon ENVELOPE 2>/dev/null && fail "canon accepted an alias whose repo is not in the config"

# guess: a repo named in the text beats the repo the session works in
best() { "$repo" guess --cwd "$tmp/home/Repos/ds/central-command" "$@" | head -1 | cut -f2; }
[ "$(best 'fix the freeplane menu')" = Repos/others/freeplane ] || fail "text did not beat cwd: $(best 'fix the freeplane menu')"
[ "$(best 'update dot_files')" = dot_files ] || fail "a repo named by its section"
[ "$(best 'something unrelated')" = Repos/ds/central-command ] || fail "cwd is the fallback"
# the alias FREEPLANE DEV (bin/prob-repo-aliases) beats the plain word freeplane in the same text
[ "$(best 'FREEPLANE DEV can we')" = Repos/enveloped/efreeplane-customizations ] || fail "alias did not win: $(best 'FREEPLANE DEV can we')"
# whole words only: 'freeplanes' and 'my_dot_files' name nothing
[ "$(best 'freeplanes and my_dot_files')" = Repos/ds/central-command ] || fail "a partial word matched"
# no evidence at all
[ "$("$repo" guess --cwd /nonexistent/dir 'hello' | head -1)" = "$(printf '0\tunknown\tno evidence')" ] || fail "no-evidence line"
# a worktree of a repo counts as the repo
git init -q "$tmp/home/Repos/ds/central-command_x" 2>/dev/null || true
cd "$tmp/home/Repos/ds/central-command"
git init -q . && git -c user.email=t@t -c user.name=t commit -q --allow-empty -m init
git worktree add -q -b wt ../central-command_wt
[ "$("$repo" guess --cwd "$tmp/home/Repos/ds/central-command_wt" | head -1 | cut -f2)" = Repos/ds/central-command ] \
    || fail "a worktree did not count as its repo"
cd "$root"

# prob-tree
cat > "$tmp/home/Repos/ds/central-command/docs/problem-stack/here.md" <<'MD'
# Problem stack — here

## Sessions

### claude-aaaaaaaa · task
- Session: aaaaaaaa-1111-2222-3333-444444444444

#### [1] ps-0001 · a confirmed one
- Pushed: 2026-12-10
- Repo: Repos/others/freeplane

#### [2] ps-0002 · a guessed one
- Pushed: 2026-12-10
- Repo: Repos/enveloped/efreeplane-customizations (guessed)

#### [3] ps-0003 · an unsure one
- Pushed: 2026-12-10
- Repo: unknown

#### [4] ps-0004 · an old one with no repo line
- Pushed: 2026-12-09

## Resolved
MD
out=$("$root/bin/prob-tree")
line() { printf '%s\n' "$out" | grep -- "$1" || fail "no line for $1 in: $out"; }
line ps-0001 | grep -q 'a confirmed one \[freeplane\]' || fail "tag of a confirmed repo: $(line ps-0001)"
line ps-0002 | grep -q '\[efreeplane-customizations?\]' || fail "a guess must show ?"
line ps-0003 | grep -q '\[unknown\]' || fail "unknown tag"
line ps-0004 | grep -q 'no repo line \[' && fail "an entry with no Repo line got a tag"

only=$("$root/bin/prob-tree" --repo freeplane)
printf '%s\n' "$only" | grep -q ps-0001 || fail "--repo lost its entry"
printf '%s\n' "$only" | grep -q 'ps-000[234]' && fail "--repo kept other repos' entries"
[ "$("$root/bin/prob-tree" --repo Repos/others/freeplane | grep -c 'ps-000')" = 1 ] || fail "--repo with a section name"
"$root/bin/prob-tree" --repo unknown | grep -q ps-0003 || fail "--repo unknown"
"$root/bin/prob-tree" --repo nothing-here | grep -q 'ps-000' && fail "--repo of a repo with no entries listed some"

by=$("$root/bin/prob-tree" --by-repo)
printf '%s\n' "$by" | grep -q '^Repos/others/freeplane   (1)' || fail "group header: $by"
printf '%s\n' "$by" | grep -q '^(no Repo: line)   (1)' || fail "untagged group: $by"
printf '%s\n' "$by" | grep -q 'ps-0002.*(repo is a guess)' || fail "a guess is not marked in --by-repo"
# untagged and unknown groups come last
[ "$(printf '%s\n' "$by" | grep '^[^ ├└]' | tail -2 | tr '\n' '|')" = "unknown   (1)|(no Repo: line)   (1)|" ] \
    || fail "group order: $(printf '%s\n' "$by" | grep '^[^ ├└]')"
echo "repo-smoke: ok"
