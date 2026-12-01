#!/bin/sh
set -eu
root=$(CDPATH='' cd -- "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
mkdir -p "$tmp/home" "$tmp/repo/codex/skills/example"
printf '%s\n' 'skill' > "$tmp/repo/codex/skills/example/SKILL.md"
HOME="$tmp/home" CODEX_HOME="$tmp/custom" "$root/bin/setup-codex-skills" "$tmp/repo"
test "$(readlink "$tmp/custom/skills/example")" = "$tmp/repo/codex/skills/example"
HOME="$tmp/home" CODEX_HOME="$tmp/custom" "$root/bin/setup-codex-skills" "$tmp/repo"
mkdir -p "$tmp/other/skills/example"
printf '%s\n' local > "$tmp/other/skills/example/SKILL.md"
HOME="$tmp/home" CODEX_HOME="$tmp/other" "$root/bin/setup-codex-skills" "$tmp/repo"
test "$(cat "$tmp/other/skills/example/SKILL.md")" = local
echo 'codex skills: ok'
