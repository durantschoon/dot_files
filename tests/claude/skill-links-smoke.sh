#!/bin/sh
# Hermetic checks for bin/setup-claude-skill-links. Scratch directory only.
set -eu

root=$(CDPATH='' cd -- "$(dirname "$0")/../.." && pwd)
script="$root/bin/setup-claude-skill-links"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM

fail() {
    echo "claude-skill-links-smoke: $*" >&2
    exit 1
}

assert_link_target() {
    link="$1"
    want="$2"
    test -L "$link" || fail "$link is not a symlink"
    got=$(readlink "$link")
    test "$got" = "$want" || fail "$link points to $got, expected $want"
}

# A synthetic dot_files repo with claude/skills/
repo="$tmp/repo"
mkdir -p \
    "$repo/claude/skills/prob-push" \
    "$repo/claude/skills/prob-tree" \
    "$repo/claude/skills/log-friction"
echo '# prob-push' > "$repo/claude/skills/prob-push/SKILL.md"
echo '# prob-tree' > "$repo/claude/skills/prob-tree/SKILL.md"
echo '# log-friction' > "$repo/claude/skills/log-friction/SKILL.md"
echo '# readme' > "$repo/claude/skills/README.md"

# 1. Fresh HOME: every skill directory is linked, nothing else
home1="$tmp/home1"
HOME="$home1" "$script" "$repo" < /dev/null || fail "fresh run failed"
assert_link_target "$home1/.claude/skills/prob-push" "$repo/claude/skills/prob-push"
assert_link_target "$home1/.claude/skills/prob-tree" "$repo/claude/skills/prob-tree"
assert_link_target "$home1/.claude/skills/log-friction" "$repo/claude/skills/log-friction"
test ! -e "$home1/.claude/skills/README.md" || fail "README.md should not be linked"
test ! -L "$home1/.claude/skills" || fail "~/.claude/skills must stay a real directory"

# 1b. skills/ in dot_files itself is linked too; claude/skills wins a collision
mkdir -p "$repo/skills/herdr-notify" "$repo/skills/prob-tree"
echo '# herdr-notify' > "$repo/skills/herdr-notify/SKILL.md"
echo '# shadowed' > "$repo/skills/prob-tree/SKILL.md"
home1b="$tmp/home1b"
HOME="$home1b" "$script" "$repo" < /dev/null || fail "skills/ run failed"
assert_link_target "$home1b/.claude/skills/herdr-notify" "$repo/skills/herdr-notify"
assert_link_target "$home1b/.claude/skills/prob-tree" "$repo/claude/skills/prob-tree"
rm -rf "$repo/skills"

# 2. Idempotent re-run
HOME="$home1" "$script" "$repo" < /dev/null || fail "idempotent re-run failed"

# 3. Existing state: Claude Code's synced/ and a skill installed as a real
#    directory are left alone; a hand-made link that already matches is kept
home2="$tmp/home2"
mkdir -p "$home2/.claude/skills/synced/foo" "$home2/.claude/skills/log-friction"
echo 'local' > "$home2/.claude/skills/log-friction/LOCAL.md"
ln -s "$repo/claude/skills/prob-tree" "$home2/.claude/skills/prob-tree"
out2=$(HOME="$home2" "$script" "$repo" < /dev/null)
printf '%s\n' "$out2" | grep -q 'NOTE: ~/.claude/skills/log-friction is a directory' || fail "missing real-dir NOTE"
test ! -L "$home2/.claude/skills/log-friction" || fail "real skill dir replaced with symlink"
test ! -e "$home2/.claude/skills/log-friction/log-friction" || fail "nested symlink created inside log-friction"
test -d "$home2/.claude/skills/synced/foo" || fail "synced/ altered"
assert_link_target "$home2/.claude/skills/prob-tree" "$repo/claude/skills/prob-tree"
assert_link_target "$home2/.claude/skills/prob-push" "$repo/claude/skills/prob-push"

# 4. Missing claude/skills (submodule not initialised) degrades with a NOTE
repo_empty="$tmp/repo_empty"
mkdir -p "$repo_empty/claude"
home3="$tmp/home3"
out3=$(HOME="$home3" "$script" "$repo_empty" < /dev/null) || fail "missing submodule run failed"
printf '%s\n' "$out3" | grep -q 'NOTE: claude/skills not found' || fail "missing claude/skills NOTE"
test ! -e "$home3/.claude/skills" || fail "created ~/.claude/skills without any skills"

echo "claude-skill-links-smoke: ok"
