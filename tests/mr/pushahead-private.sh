#!/usr/bin/env bash
# pushahead-private sets and clears the pushahead.private key in submodules
# from what each remote's host says, and never guesses.
# Real git submodules in a scratch HOME; `gh' is a stub that answers by repo.
set -euo pipefail

here=$(cd "$(dirname "$0")/../.." && pwd)
# The physical path: git prints submodule paths that way (macOS /tmp is a link).
scratch=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$scratch"' EXIT
export HOME=$scratch GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=$scratch/gitconfig
export PUSHAHEAD_PRIVATE_LIST=$scratch/private-mrconfig
printf '[user]\n\tname = Test\n\temail = test@example.invalid\n[init]\n\tdefaultBranch = main\n[commit]\n\tgpgsign = false\n' >"$GIT_CONFIG_GLOBAL"

mkdir -p "$scratch/bin"
cat >"$scratch/bin/gh" <<'STUB'
#!/bin/sh
# gh api repos/OWNER/REPO --jq .visibility
printf '%s\n' "$*" >>"$HOME/gh.calls"
[ -n "${STUB_GH_FAILS:-}" ] && exit 1
case $2 in
  repos/someone/secret | repos/someone/aliased) echo private ;;
  repos/someone/open) echo public ;;
  repos/someone/company) echo internal ;;
  *) exit 1 ;;
esac
STUB
chmod +x "$scratch/bin/gh"
PATH=$scratch/bin:$PATH

mark() { bash "$here/bin/pushahead-private" "$@"; }
fail() { echo "FAIL: $*" >&2; exit 1; }
# key SUBMODULE: the key as the submodule's own config has it, or "-".
key() { git -C "$scratch/envelope/$1" config --local --get pushahead.private || echo -; }
# keys: every submodule's key on one line, in the order they were added.
keys() { echo "$(key secret) $(key aliased) $(key open) $(key company) $(key bucket) $(key rad) $(key byhand)"; }

# A parent on the private list, with one submodule per kind of remote.
git init -q "$scratch/envelope"
git -C "$scratch/envelope" commit -q --allow-empty -m base
# add_submodule NAME URL: a submodule whose origin is then rewritten to URL.
add_submodule() {
  git init -q --bare "$scratch/$1.git"
  git clone -q "$scratch/$1.git" "$scratch/$1-seed" 2>/dev/null
  git -C "$scratch/$1-seed" commit -q --allow-empty -m base
  git -C "$scratch/$1-seed" push -q origin HEAD:main
  git -C "$scratch/envelope" -c protocol.file.allow=always submodule --quiet add "$scratch/$1.git" "$1"
  git -C "$scratch/envelope/$1" remote set-url origin "$2"
}
add_submodule secret git@github.com:someone/secret.git
add_submodule aliased git@github.com-alias:someone/aliased.git
add_submodule open https://github.com/someone/open
add_submodule company git@github.com:someone/company.git
add_submodule bucket git@ssh.bitbucket.org:team/bucket.git
add_submodule rad rad://z3MNVqPxoKmHE2HUSA98RU8qaZdco
add_submodule byhand git@github.com:someone/secret.git
git -C "$scratch/envelope" commit -q -m submodules
# A repo on the list with no submodules, and one that is not on the list.
git init -q "$scratch/plain"
printf '[%s]\ncheckout = true\n' envelope plain missing >"$PUSHAHEAD_PRIVATE_LIST"

git -C "$scratch/envelope/open" config --local pushahead.private true    # marked, but public
git -C "$scratch/envelope/byhand" config --local pushahead.private false # kept off by hand
git -C "$scratch/envelope" config --local pushahead.private true         # the parent's own key is not a submodule's
before="- - true - - - false"
[ "$(keys)" = "$before" ] || fail "setup: $(keys)"

# ls: says what the host says, flags the public one that is marked, exits 1.
status=0
table=$(mark ls) || status=$?
[ "$status" -eq 1 ] || fail "ls must exit 1 while a marked submodule is public, got $status"
[ "$(printf '%s\n' "$table" | wc -l)" -eq 7 ] || fail "ls: one line per submodule: $table"
printf '%s\n' "$table" | grep -Eq '^envelope +open +public +true +MARKED BUT PUBLIC' || fail "ls did not flag open: $table"
printf '%s\n' "$table" | grep -Eq '^envelope +aliased +private +- +not marked' || fail "ls: ssh host alias: $table"
printf '%s\n' "$table" | grep -Eq '^envelope +company +unknown ' || fail "ls: internal is unknown: $table"
printf '%s\n' "$table" | grep -Eq '^envelope +rad +unknown ' || fail "ls: Radicle is unknown: $table"
printf '%s\n' "$table" | grep -Eq '^envelope +bucket +private ' || fail "ls: Bitbucket is private: $table"
grep -q 'team/bucket' "$HOME/gh.calls" && fail "Bitbucket must not be asked of GitHub"

# sync --dry-run: says what it would do, changes nothing.
out=$(mark sync --dry-run)
[ "$(keys)" = "$before" ] || fail "dry run changed a key: $(keys)"
printf '%s\n' "$out" | grep -q 'would mark private: envelope/secret' || fail "dry run: $out"
printf '%s\n' "$out" | grep -q '3 to mark, 1 to clear; 1 already right, 2 unknown left alone' || fail "dry run count: $out"

# A failing gh makes every GitHub answer unknown: nothing is marked or
# cleared on a guess.  Bitbucket needs no gh.
out=$(STUB_GH_FAILS=1 mark sync)
[ "$(keys)" = "- - true - true - false" ] || fail "failing gh: $(keys)"
git -C "$scratch/envelope/bucket" config --local --unset pushahead.private

# sync: private marked, public cleared, unknown and by-hand left alone.
out=$(mark sync)
[ "$(keys)" = "true true - - true - false" ] || fail "sync: $(keys)"
printf '%s\n' "$out" | grep -q 'clear the mark, the remote is public: envelope/open' || fail "sync output: $out"
printf '%s\n' "$out" | grep -q '3 marked, 1 cleared; 1 already right, 2 unknown left alone' || fail "sync count: $out"

# A second sync has nothing to do, and ls is clean.
out=$(mark sync)
printf '%s\n' "$out" | grep -q '^pushahead-private: 0 marked, 0 cleared; 5 already right, 2 unknown left alone$' || fail "second sync: $out"
mark ls >/dev/null || fail "ls must exit 0 once nothing marked is public"

# No readable list: an error, not an empty table.
if PUSHAHEAD_PRIVATE_LIST=$scratch/absent mark ls >/dev/null 2>&1; then
  fail "a missing private list must be an error"
fi
if mark >/dev/null 2>&1 || mark sync --force >/dev/null 2>&1; then
  fail "no subcommand, or an unknown option, must be a usage error"
fi

echo "pushahead-private: ok"
