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

# --- sweep: report-only by default, --apply writes, silent when settled ---
proj=$tmp/projects/-scratch
mkdir -p "$proj"
cat > "$f" <<'MD'
## Sessions

### claude-aaaaaaaa · cut off
- Session: aaaaaaaa-1111-2222-3333-444444444444

### claude-bbbbbbbb · closed normally
- Session: bbbbbbbb-1111-2222-3333-444444444444

### claude-cccccccc · resumed after a mark
- Session: cccccccc-1111-2222-3333-444444444444
- Status: limit-hit 2026-11-01 00:00 · old

## Resolved
MD
real='{"type":"assistant","message":{"model":"claude-opus-5-5","content":[{"type":"text","text":"Pushed."}]}}'
notice='{"type":"assistant","message":{"model":"<synthetic>","content":[{"type":"text","text":"You'"'"'ve hit your weekly limit · resets Sep 27 at 4am (America/New_York)"}]}}'
printf '%s\n%s\n{"type":"cost-state"}\n' "$real" "$notice" > "$proj/aaaaaaaa-1111-2222-3333-444444444444.jsonl"
printf '%s\n{"type":"cost-state"}\n' "$real" > "$proj/bbbbbbbb-1111-2222-3333-444444444444.jsonl"
printf '%s\n' "$real" > "$proj/cccccccc-1111-2222-3333-444444444444.jsonl"
before=$(cat "$f")
out=$("$mark" --file "$f" --projects "$tmp/projects" --sweep)
echo "$out" | grep -q 'claude-aaaaaaaa: would mark limit-hit (resets Sep 27 at 4am' || fail "sweep missed the cut-off session: $out"
echo "$out" | grep -q 'claude-cccccccc: would clear' || fail "sweep missed the stale mark: $out"
echo "$out" | grep -q 'claude-bbbbbbbb' && fail "sweep touched a normally closed session"
[ "$(cat "$f")" = "$before" ] || fail "report-only sweep edited the file"
"$mark" --file "$f" --projects "$tmp/projects" --sweep --apply >/dev/null
grep -A3 'claude-aaaaaaaa' "$f" | grep -q '^- Status: limit-hit .* · resets Sep 27' || fail "--apply did not mark"
grep -A3 'claude-cccccccc' "$f" | grep -q Status && fail "--apply did not clear"
[ -z "$("$mark" --file "$f" --projects "$tmp/projects" --sweep)" ] || fail "settled sweep is not silent"
echo "mark-smoke: sweep ok"
echo "mark-smoke: ok"
