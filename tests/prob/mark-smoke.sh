#!/bin/sh
# Hermetic checks for bin/prob-mark on a scratch stack file.
set -eu
root=$(CDPATH='' cd -- "$(dirname "$0")/../.." && pwd)
mark=$root/bin/prob-mark
tmp=$(mktemp -d)
trap 'command rm -rf "$tmp"' EXIT HUP INT TERM
fail() { echo "mark-smoke: $*" >&2; exit 1; }

f=$tmp/host.md
cat > "$f" <<'MD'
# Problem stack — host

## Sessions

### claude-aaaaaaaa · first task
- Session: aaaaaaaa-1111-2222-3333-444444444444
- Resume: `claude --resume aaaaaaaa-1111-2222-3333-444444444444`

#### [1] ps-0001 · keep me
- Pushed: 2026-11-30

### claude-bbbbbbbb · second task
- Session: bbbbbbbb-1111-2222-3333-444444444444

## Resolved
MD

"$mark" --file "$f" claude-aaaaaaaa limit-hit waiting for reset >/dev/null
grep -q '^- Status: limit-hit .* · waiting for reset$' "$f" || fail "status not written"
# Lands in the root's field block, before the blank line and the entry.
awk '/^- Status:/{s=NR} /^$/{if(!b&&s)b=NR} END{exit !(s&&b&&s<b)}' "$f" || fail "status outside root block"
"$mark" --file "$f" aaaaaaaa parked >/dev/null
[ "$(grep -c '^- Status:' "$f")" = 1 ] || fail "second mark duplicated the line"
grep -q 'parked' "$f" || fail "status not replaced"
grep -q 'ps-0001 · keep me' "$f" || fail "entry damaged"
grep -A3 'claude-bbbbbbbb' "$f" | grep -q Status && fail "other root touched"
"$mark" --file "$f" aaaaaaaa-1111-2222-3333-444444444444 clear >/dev/null
grep -q '^- Status:' "$f" && fail "clear left the line"
"$mark" --file "$f" nosuch limit-hit 2>/dev/null && fail "unknown root accepted"
"$mark" --file "$f" claude-aaaaaaaa bogus 2>/dev/null && fail "bad status accepted"
echo "mark-smoke: ok"
