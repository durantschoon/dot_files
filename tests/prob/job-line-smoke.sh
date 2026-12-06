#!/bin/sh
# Hermetic checks for the `job:` line of a stack root in bin/prob-tree.
#
# A root's `job:` line holds the job's fixed id (t-xxxx; legacy jb-xxxx, both
# read: bin/job-id-prefixes).  On the machine the
# stack file belongs to, prob-tree looks the id up in the agent registry and
# shows the job's CURRENT name, so a rename (job-rename) does not leave the
# tree showing a session that no longer exists.  Ids are per machine: another
# machine's root shows its id and what its `tmux:` line recorded, no lookup.
set -eu
root=$(CDPATH='' cd -- "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d)
trap 'command rm -rf "$tmp"' EXIT HUP INT TERM
fail() { echo "job-line-smoke: $*" >&2; exit 1; }

central=$tmp/Repos/ds/central-command
mkdir -p "$central/.git" "$central/docs/problem-stack" "$tmp/xdg/agent-jobs" "$tmp/tmux"
cat > "$central/docs/problem-stack/here.md" <<'MD'
# Problem stack — here

## Sessions

### claude-aaaaaaaa · renamed since it was recorded
- Session: aaaaaaaa-1111-2222-3333-444444444444
- cwd: /nowhere/repo
- tmux: `repo-TBD-sonnet`, pane `%1`
- job: `jb-aaaa`

#### [1] ps-0001 · an open problem
- Pushed: 2026-12-06

### claude-bbbbbbbb · id nothing on this machine holds
- Session: bbbbbbbb-1111-2222-3333-444444444444
- tmux: `repo-other`
- job: here/jb-zzzz

#### [1] ps-0002 · another
- Pushed: 2026-12-06

### claude-cccccccc · recorded by name only
- Session: cccccccc-1111-2222-3333-444444444444
- tmux: `repo-plain`

#### [1] ps-0003 · a third
- Pushed: 2026-12-06

### claude-eeeeeeee · a t- id, renamed since it was recorded
- Session: eeeeeeee-1111-2222-3333-444444444444
- tmux: `repo-TBD-fable`
- job: `t-bbbb`

#### [1] ps-0005 · a t- problem
- Pushed: 2026-12-06

### claude-ffffffff · a t- id nothing on this machine holds
- Session: ffffffff-1111-2222-3333-444444444444
- tmux: `repo-other2`
- job: here/t-zzzz

#### [1] ps-0006 · another t- problem
- Pushed: 2026-12-06

## Resolved
MD
cat > "$central/docs/problem-stack/far.md" <<'MD'
# Problem stack — far

## Sessions

### claude-dddddddd · the same id on another machine
- Session: dddddddd-1111-2222-3333-444444444444
- tmux: `elsewhere-fable`
- job: `jb-aaaa`

#### [1] ps-0004 · far away
- Pushed: 2026-12-06

### claude-gggggggg · the same t- id on another machine
- Session: gggggggg-1111-2222-3333-444444444444
- tmux: `elsewhere-opus`
- job: `t-bbbb`

#### [1] ps-0007 · far away too
- Pushed: 2026-12-06

## Resolved
MD
# The registry record of jb-aaaa: renamed from TBD-sonnet to icons.
cat > "$tmp/xdg/agent-jobs/local.job.repo.icons.conf" <<'CONF'
engine=claude
task=icons
name=repo-icons
root=/nowhere/repo
id=jb-aaaa
relaunch=true
CONF
# The registry record of t-bbbb: renamed from TBD-fable to maps.
cat > "$tmp/xdg/agent-jobs/local.job.repo.maps.conf" <<'CONF'
engine=claude
task=maps
name=repo-maps
root=/nowhere/repo
id=t-bbbb
relaunch=true
CONF

out=$(HOME=$tmp XDG_DATA_HOME=$tmp/xdg TMUX_TMPDIR=$tmp/tmux PROB_HOST=here "$root/bin/prob-tree")
line() { printf '%s\n' "$out" | grep -- "$1" || fail "no line for $1 in: $out"; }

line claude-aaaaaaaa | grep -q 'job jb-aaaa repo-icons' || fail "the id was not looked up to the current name"
line claude-aaaaaaaa | grep -q 'repo-TBD-sonnet' && fail "the stale recorded name is still shown"
line claude-bbbbbbbb | grep -q 'job jb-zzzz; tmux repo-other' || fail "an id with no record should show beside the recorded name"
line claude-cccccccc | grep -q '(.*tmux repo-plain' || fail "a root without a job line changed"
line claude-cccccccc | grep -q 'job jb-' && fail "a root without a job line shows a job"
line claude-dddddddd | grep -q 'job jb-aaaa; tmux elsewhere-fable' || fail "another machine's id must not be looked up here"
line claude-dddddddd | grep -q 'repo-icons' && fail "another machine's root took this machine's name"
# The same cases for a `t-' id (stage 39): both prefixes are read.
line claude-eeeeeeee | grep -q 'job t-bbbb repo-maps' || fail "a t- id was not looked up to the current name"
line claude-eeeeeeee | grep -q 'repo-TBD-fable' && fail "the stale recorded name of a t- root is still shown"
line claude-ffffffff | grep -q 'job t-zzzz; tmux repo-other2' || fail "a t- id with no record should show beside the recorded name"
line claude-gggggggg | grep -q 'job t-bbbb; tmux elsewhere-opus' || fail "another machine's t- id must not be looked up here"
line claude-gggggggg | grep -q 'repo-maps' && fail "another machine's t- root took this machine's name"
echo "job-line-smoke: ok"
