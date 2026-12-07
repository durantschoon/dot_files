#!/bin/sh
# Hermetic checks for stage 39: session ids minted as `t-', both id prefixes
# read, both stack formats read by bin/prob-tree, and bin/prob-format-migrate.
#
#   sh tests/prob/format2-smoke.sh
#
# Never touches live state: HOME, XDG_DATA_HOME and TMUX_TMPDIR are scratch
# directories under one `mktemp -d', TMUX is unset so tmux cannot reach the
# user's server through it, no tmux server is started (the code under test
# only lists sessions), and the stack files are fixtures in the scratch HOME.
#
# Numbers in the messages are the stage prompt's enumerated tests.
set -eu
root=$(CDPATH='' cd -- "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d)
trap 'command rm -rf "$tmp"' EXIT HUP INT TERM
fail() { echo "format2-smoke: FAIL: $*" >&2; exit 1; }
pass=0
ok() { pass=$((pass + 1)); }

unset TMUX CLAUDE_SESSION_ID
export HOME="$tmp" XDG_DATA_HOME="$tmp/xdg" TMUX_TMPDIR="$tmp/tmux"
reg=$XDG_DATA_HOME/agent-jobs
central=$tmp/Repos/ds/central-command
stacks=$central/docs/problem-stack
mkdir -p "$reg" "$TMUX_TMPDIR" "$stacks" "$central/.git" "$tmp/fakebin"
host=$(python3 -c 'import socket; print(socket.gethostname().split(".")[0])')

record() { # LABEL NAME TASK ID
  printf 'engine=claude\ntask=%s\nname=%s\nroot=/nowhere/repo\nid=%s\nrelaunch=true\n' "$3" "$2" "$4" > "$reg/$1.conf"
}

# ---------------------------------------------------------------- 1. minting
# A fake `od' on PATH stands in for /dev/urandom: its first answer spells
# `aaaa', every later one `bbbb'.  The registry already holds t-aaaa, so the
# mint must skip it and print t-bbbb.
cat > "$tmp/fakebin/od" <<'SH'
#!/bin/sh
n=$(cat "$HOME/od.count" 2>/dev/null || echo 0)
echo $((n + 1)) > "$HOME/od.count"
if [ "$n" -eq 0 ]; then echo " 0 0 0 0"; else echo " 1 1 1 1"; fi
SH
chmod +x "$tmp/fakebin/od"
record local.job.repo.taken repo-taken taken t-aaaa
mint() {
  PATH="$tmp/fakebin:$PATH" zsh -f -c 'source "$1/.jobs.zsh" && source "$1/.agent-jobs.zsh" && _agent_job_id_mint' _ "$root"
}
rm -f "$HOME/od.count"
id=$(mint) || fail "1: _agent_job_id_mint failed"
case $id in t-[a-z0-9][a-z0-9][a-z0-9][a-z0-9]) ok ;; *) fail "1: minted '$id', not t- and four [a-z0-9]" ;; esac
case $id in jb-*) fail "1: minted a jb- id: $id" ;; *) ok ;; esac
[ "$id" = t-bbbb ] || fail "1: minted '$id'; t-aaaa is taken and t-bbbb was next"; ok
rm -f "$HOME/od.count" "$reg/local.job.repo.taken.conf"
[ "$(mint)" = t-aaaa ] || fail "1: with nothing taken the first draw (t-aaaa) should be minted"; ok

# ------------------------------------------------- 2. resolving both prefixes
record local.job.repo.new repo-new new t-aaaa
record local.job.repo.old repo-old old jb-bbbb
ids=$root/bin/session-ids
[ "$("$ids" resolve t-aaaa 2>&1)" = "t-aaaa	repo-new	down" ] || fail "2: session-ids resolve t-aaaa"; ok
[ "$("$ids" resolve "$host/t-aaaa" 2>&1)" = "t-aaaa	repo-new	down" ] || fail "2: session-ids resolve HOST/t-aaaa"; ok
[ "$("$ids" resolve jb-bbbb 2>&1)" = "jb-bbbb	repo-old	down" ] || fail "2: session-ids resolve legacy jb-bbbb"; ok
[ "$("$ids" resolve "$host/jb-bbbb" 2>&1)" = "jb-bbbb	repo-old	down" ] || fail "2: session-ids resolve HOST/jb-bbbb"; ok
set +e
err=$("$ids" resolve elsewhere/t-aaaa 2>&1 >/dev/null); rc=$?
set -e
[ $rc -eq 1 ] || fail "2: another machine's id should exit 1, got $rc"; ok
[ "$err" = "session-ids: elsewhere/t-aaaa names a session on elsewhere; this is $host" ] \
  || fail "2: another machine's id: unexpected message '$err'"; ok

# The same through the resolver of .agent-tasks.zsh (task-rename uses it), by
# the old names of its stub and of the function, which must keep working.
resolve() {
  zsh -f -c 'source "$1/.jobs.zsh" && source "$1/.agent-jobs.zsh" && _job_rename_resolve test "$2" && print -r -- "${reply[3]} ${reply[6]}"' _ "$root" "$1" 2>&1
}
[ "$(resolve t-aaaa)" = "new t-aaaa" ] || fail "2: _job_rename_resolve t-aaaa: $(resolve t-aaaa)"; ok
[ "$(resolve "$host/t-aaaa")" = "new t-aaaa" ] || fail "2: _job_rename_resolve HOST/t-aaaa"; ok
[ "$(resolve jb-bbbb)" = "old jb-bbbb" ] || fail "2: _job_rename_resolve jb-bbbb"; ok
[ "$(resolve elsewhere/t-aaaa)" = "test: 'elsewhere/t-aaaa' is a task on elsewhere; this is $host. Rename it there." ] \
  || fail "2: _job_rename_resolve elsewhere/t-aaaa: $(resolve elsewhere/t-aaaa)"; ok
[ "$(resolve t-zzzz)" = "test: no registered task has the id t-zzzz (session-ids --all lists them)" ] \
  || fail "2: _job_rename_resolve of an unknown t- id"; ok

# --------------------------------------------------- 4-6. prob-tree, format 2
cat > "$stacks/here.md" <<'MD'
# Problem stack — here

## Sessions

### claude-11111111 · format one with an id
- Session: 11111111-aaaa-bbbb-cccc-dddddddddddd
- tmux: `repo-TBD-sonnet`
- job: `t-aaaa`

#### [1] ps-0101 · one
- Pushed: 2026-12-06

### claude-22222222 · format two, same id
- Format: 2
- Session: t-aaaa
- Conversation: 22222222-aaaa-bbbb-cccc-dddddddddddd
- tmux: `repo-TBD-sonnet`

#### [1] ps-0102 · two
- Pushed: 2026-12-06

### claude-33333333 · format two, two conversations
- Format: 2
- Session: here/jb-bbbb
- Conversation: 33333333-0000-0000-0000-000000000001, 33333333-0000-0000-0000-000000000002

#### [1] ps-0103 · three
- Pushed: 2026-12-06

### claude-99999999 · a format from the future
- Format: 9
- Session: t-cccc
- Wibble: 99999999-0000-0000-0000-000000000000

#### [1] ps-0109 · nine
- Pushed: 2026-12-06

### claude-44444444 · after the unknown one
- Session: 44444444-aaaa-bbbb-cccc-dddddddddddd
- tmux: `repo-plain`

#### [1] ps-0104 · four
- Pushed: 2026-12-06

## Resolved
MD
tree() { PROB_HOST=here "$root/bin/prob-tree" "$@" 2>"$tmp/tree.err"; }
line() { printf '%s\n' "$out" | grep -- "$1 · " || fail "no line for $1 in: $out"; }

out=$(tree --session 22222222-aaaa-bbbb-cccc-dddddddddddd)
line claude-11111111 | grep -q 'job t-aaaa repo-new' || fail "3: a format-1 t- id was not looked up to the current name"; ok
line claude-22222222 | grep -q 'job t-aaaa repo-new' || fail "4: a format-2 root does not show the same current name"; ok
line claude-22222222 | grep -q '(this session)' || fail "4: the format-2 marker does not follow Conversation:"; ok
line claude-11111111 | grep -q '(this session)' && fail "4: a format-1 root with another uuid is marked"; ok
out=$(tree --session t-aaaa)
printf '%s\n' "$out" | grep -q '(this session)' && fail "4: the session id itself must not match a calling conversation uuid"; ok

out=$(tree --session 33333333-0000-0000-0000-000000000001)
line claude-33333333 | grep -q '(this session)' || fail "6: the first of two conversations is not this session"; ok
line claude-33333333 | grep -q 'job jb-bbbb repo-old' || fail "6: a format-2 HOST/jb- session id was not looked up"; ok
out=$(tree --session 33333333-0000-0000-0000-000000000002)
line claude-33333333 | grep -q '(this session)' || fail "6: the second of two conversations is not this session"; ok
line claude-22222222 | grep -q '(this session)' && fail "6: another format-2 root is marked"; ok

line claude-99999999 | grep -q 'Format: 9 (unknown; not read)' || fail "5: the unknown format is not shown"; ok
grep -q 'claude-99999999: unknown `Format: 9`' "$tmp/tree.err" || fail "5: no warning on stderr for Format: 9: $(cat "$tmp/tree.err")"; ok
[ "$(grep -c 'Format: 9' "$tmp/tree.err")" -eq 1 ] || fail "5: the warning is not one line"; ok
line claude-99999999 | grep -q 'job ' && fail "5: an id was guessed from an unknown format"; ok
line claude-44444444 | grep -q 'tmux repo-plain' || fail "5: the root after the unknown one did not render"; ok
printf '%s\n' "$out" | grep -q 'ps-0104 · four' || fail "5: the entries after the unknown root did not render"; ok

# ------------------------------------------- 7-9. prob-format-migrate
mig=$root/bin/prob-format-migrate
fx=$tmp/migrate.md
cat > "$fx" <<'MD'
# Problem stack — here

## Sessions

### claude-aaaaaaaa · has an id
- Session: aaaaaaaa-1111-2222-3333-444444444444
- cwd: /nowhere/repo
- tmux: `repo-TBD-sonnet`, pane `%1`
- job: `t-aaaa`
- Resume: `claude --resume aaaaaaaa-1111-2222-3333-444444444444`

#### [1] ps-0201 · an open problem
- Pushed: 2026-12-06
- job: `t-aaaa` (an entry field, outside the root block: never touched)

### claude-cccccccc · no id
- Session: cccccccc-1111-2222-3333-444444444444
- tmux: `repo-plain`

#### [1] ps-0203 · a third
- Pushed: 2026-12-06

### claude-eeeeeeee · already format two
- Format: 2
- Session: t-eeee
- Conversation: eeeeeeee-1111-2222-3333-444444444444

(no open problems)

## Closed sessions

### claude-ffffffff · closed
- Session: ffffffff-1111-2222-3333-444444444444
- job: `jb-ffff`

## Resolved

### ps-0001 · done
- job: `jb-aaaa`
MD
sum() { cksum < "$1"; }
before=$(sum "$fx")
dry=$("$mig" "$fx") || fail "7: the dry run exited non-zero"
[ "$(sum "$fx")" = "$before" ] || fail "7: the dry run wrote the file"; ok
[ "$(printf '%s\n' "$dry" | grep -c '^claude-')" -eq 3 ] || fail "7: expected three root lines, got: $dry"; ok
printf '%s\n' "$dry" | grep -q '^claude-aaaaaaaa: convert: add Format: 2; Session: aaaaaaaa-1111-2222-3333-444444444444 -> t-aaaa' \
  || fail "7: the convertible root's plan: $dry"; ok
printf '%s\n' "$dry" | grep -q '^claude-cccccccc: no id; not converted' || fail "7: the root without an id: $dry"; ok
printf '%s\n' "$dry" | grep -q '^claude-eeeeeeee: already format 2; left alone' || fail "7: the format-2 root: $dry"; ok
printf '%s\n' "$dry" | grep -q 'nothing written' || fail "7: the dry run does not say nothing was written"; ok
[ "$(printf '%s\n' "$dry" | grep '^claude-' | sort -u | wc -l)" -eq 3 ] || fail "7: the three lines are not distinct"; ok

name_before=$(cp "$fx" "$stacks/here.md" && tree | grep "claude-aaaaaaaa · ")
cp "$fx" "$tmp/copy.md"
"$mig" "$tmp/copy.md" --apply > "$tmp/apply.out" || fail "8: --apply exited non-zero"
cat > "$tmp/expected-block" <<'MD'
- Format: 2
- Session: t-aaaa
- Conversation: aaaaaaaa-1111-2222-3333-444444444444
- cwd: /nowhere/repo
- tmux: `repo-TBD-sonnet`, pane `%1`
- Resume: `claude --resume aaaaaaaa-1111-2222-3333-444444444444`
MD
sed -n '6,11p' "$tmp/copy.md" > "$tmp/got-block"
cmp -s "$tmp/expected-block" "$tmp/got-block" || fail "8: the converted block: $(cat "$tmp/got-block")"; ok
# Everything but the converted block, byte for byte.
{ sed -n '1,5p' "$fx"; sed -n '11,$p' "$fx"; } > "$tmp/rest-before"
{ sed -n '1,5p' "$tmp/copy.md"; sed -n '12,$p' "$tmp/copy.md"; } > "$tmp/rest-after"
diff "$tmp/rest-before" "$tmp/rest-after" > "$tmp/rest.diff" || fail "8: the rest of the file changed: $(cat "$tmp/rest.diff")"; ok
grep -q '^- job: `jb-ffff`$' "$tmp/copy.md" || fail "8: a closed session's job line was touched"; ok
once=$(sum "$tmp/copy.md")
again=$("$mig" "$tmp/copy.md" --apply) || fail "8: the second --apply exited non-zero"
[ "$(sum "$tmp/copy.md")" = "$once" ] || fail "8: the second --apply changed the file"; ok
printf '%s\n' "$again" | grep -q 'nothing to convert' || fail "8: the second --apply does not say there was nothing to do: $again"; ok
cp "$tmp/copy.md" "$stacks/here.md"
name_after=$(tree | grep "claude-aaaaaaaa · ")
[ "$name_after" = "$name_before" ] || fail "8: prob-tree renders the converted root differently: '$name_before' vs '$name_after'"; ok
printf '%s\n' "$name_after" | grep -q 'job t-aaaa repo-new' || fail "8: the converted root lost its current name: $name_after"; ok

# 9. the root without a job: line stays format 1.
sed -n '/^### claude-cccccccc/,/^$/p' "$tmp/copy.md" > "$tmp/c-after"
sed -n '/^### claude-cccccccc/,/^$/p' "$fx" > "$tmp/c-before"
cmp -s "$tmp/c-before" "$tmp/c-after" || fail "9: the root without a job: line changed"; ok
grep -q 'Format' "$tmp/c-after" && fail "9: the root without a job: line gained a Format line"; ok

# Usage errors and an unreadable file exit 2.
set +e
"$mig" >/dev/null 2>&1; rc1=$?
"$mig" "$tmp/no-such-file.md" >/dev/null 2>&1; rc2=$?
"$mig" "$fx" --bogus >/dev/null 2>&1; rc3=$?
set -e
[ $rc1 -eq 2 ] && [ $rc2 -eq 2 ] && [ $rc3 -eq 2 ] || fail "usage/unreadable exits: $rc1 $rc2 $rc3 (want 2 2 2)"; ok

echo "format2-smoke: ok ($pass checks)"
