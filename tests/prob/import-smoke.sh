#!/bin/sh
# Hermetic checks for the `For:` / prob-import hand-off: bin/prob-tree marks
# entries as moved or awaiting import, and bin/prob-notice-drain prompts a
# central-command session on the target machine once. Scratch HOME only.
set -eu
root=$(CDPATH='' cd -- "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d)
trap 'command rm -rf "$tmp"' EXIT HUP INT TERM
fail() { echo "import-smoke: $*" >&2; exit 1; }

central=$tmp/Repos/ds/central-command
mkdir -p "$central/docs/problem-stack" "$central/logs/prob-notices"
git init -q "$central"

# geeeks stood in for minius: one entry already imported, one not, one its own.
cat > "$central/docs/problem-stack/geeeks.md" <<'MD'
# Problem stack — geeeks

## Sessions

### claude-gggggggg · stand-in for minius
- Session: gggggggg-1111-2222-3333-444444444444

#### [1] ps-wait · fix the Mac's launchd agent
- For: minius
- Next action: run launchctl list on minius

#### [2] ps-done · already carried over
- For: minius

#### [3] ps-mine · a geeeks problem

## Resolved
MD

cat > "$central/docs/problem-stack/minius.md" <<'MD'
# Problem stack — minius

## Sessions

### claude-mmmmmmmm · central-command on minius
- Session: mmmmmmmm-1111-2222-3333-444444444444

#### [1] ps-done · already carried over
- Imported: 2026-12-04 12:00 from geeeks/claude-gggggggg

## Resolved
MD

# 1. prob-tree on minius: ps-wait is to import here, ps-done shows as moved
out=$(HOME=$tmp PROB_HOST=minius "$root/bin/prob-tree")
printf '%s\n' "$out" | grep -q 'ps-done · already carried over   → moved to minius' || fail "ps-done not shown as moved"
printf '%s\n' "$out" | grep -q 'ps-wait · fix the Mac.s launchd agent   → for minius, awaiting import' || fail "ps-wait not marked awaiting"
printf '%s\n' "$out" | grep -A1 '^\*\*To import here\*\*' | grep -q 'ps-wait' || fail "ps-wait missing from To import here"
printf '%s\n' "$out" | grep -q 'ps-mine · a geeeks problem$' || fail "an entry without For: was decorated"
printf '%s\n' "$out" | grep '^- ' | grep -q 'ps-done' && fail "moved entry listed as awaiting"

# 2. prob-tree elsewhere: the same entry is awaiting import on its own machine
out=$(HOME=$tmp PROB_HOST=orb-guix "$root/bin/prob-tree")
printf '%s\n' "$out" | grep -A1 '^\*\*Awaiting import on their machine\*\*' | grep -q 'ps-wait .* -> minius' || fail "awaiting list wrong away from minius"
printf '%s\n' "$out" | grep -q '^\*\*To import here' && fail "To import here shown on the wrong machine"

# 3. prob-notice-drain prompts a central-command session on minius, once
drain() { printf '{"session_id":"%s","cwd":"%s"}' "$1" "$2" | HOME=$tmp PROB_HOST=minius "$root/bin/prob-notice-drain"; }
out=$(drain sess-1 "$central")
printf '%s\n' "$out" | grep -q 'PROBLEM-STACK IMPORT' || fail "no import prompt in central-command"
printf '%s\n' "$out" | grep -q 'ps-wait on geeeks' || fail "import prompt does not name ps-wait"
printf '%s\n' "$out" | grep -q 'ps-done' && fail "import prompt names an entry already imported"
[ -z "$(drain sess-1 "$central")" ] || fail "import prompt repeated in the same session"
[ -n "$(drain sess-2 "$central/docs")" ] || fail "a new session inside central-command was not told"

# 4. ...but stays silent outside central-command and on other machines
[ -z "$(drain sess-3 "$tmp")" ] || fail "import prompt outside central-command"
out=$(printf '{"session_id":"sess-4","cwd":"%s"}' "$central" | HOME=$tmp PROB_HOST=orb-guix "$root/bin/prob-notice-drain")
[ -z "$out" ] || fail "import prompt on a machine the entry is not for"

echo "import-smoke: ok"
