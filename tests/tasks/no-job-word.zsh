#!/usr/bin/env -S zsh -f
# -*- mode: sh; -*-
#
# tests/tasks/no-job-word.zsh -- find a "job" that the 2026-12-06 rename forgot.
#
#   ./tests/tasks/no-job-word.zsh [-v]     (part of make check-tasks-tests)
#
# On 2026-12-06 the word "job" was dropped: a job is now a task, a running
# agent a session (central-command docs/DECISIONS.md). This gate greps every
# file git knows about -- tracked, and untracked but not ignored, so a new file
# is caught before its first commit -- for `job' in any letter case, as a word
# or inside an identifier (JOB_HOSTS, _job_tee, .jobs.zsh), and for a path
# that contains it. Submodules are not searched. Every hit must be covered by
# a line of the allowlist beside this file, tests/tasks/no-job-word.allow:
#
#   PATH:REGEX  # WHY
#
#   PATH   a path from the repo root, a zsh pattern (`home/*.scm', `docs/stages/*')
#   REGEX  an extended regular expression, matched case-insensitively against
#          the line; `.*' covers the whole file. A hit on the PATH itself (the
#          file's name contains `job') is matched as the line `<path>'.
#   WHY    required: the reason the word stays. The coordinator reads them all.
#
# Lines starting with `#' and blank lines are comments. An entry with no WHY
# is an error. `-v' also lists entries that no longer cover anything (40b
# deletes its lines as it goes; a stale line is not a failure).
#
# Exit status: 0 nothing uncovered, 1 hits outside the allowlist, 2 a bad
# allowlist.

emulate -L zsh
setopt no_nomatch extended_glob

typeset -g WT=${${0:A:h}:h:h}
typeset -g ALLOW=${0:A:h}/no-job-word.allow
integer verbose=0; [[ ${1-} == -v ]] && verbose=1

[[ -r $ALLOW ]] || { print -u2 "no-job-word: cannot read $ALLOW"; exit 2 }

# The allowlist, as parallel arrays.
typeset -ga A_PATH A_RE A_WHY A_LINE
typeset -gA A_USED
integer ln=0
local raw entry why
while IFS= read -r raw || [[ -n $raw ]]; do
  (( ln++ ))
  [[ $raw == [[:space:]]#(\#*|) ]] && continue
  if [[ $raw != *'  # '* ]]; then
    print -u2 "no-job-word: $ALLOW:$ln: no reason (\`PATH:REGEX  # WHY'): $raw"; exit 2
  fi
  entry=${raw%%  \# *}; why=${raw#*  \# }
  entry=${entry%%[[:space:]]#}
  if [[ $entry != ?*:?* || -z ${why//[[:space:]]/} ]]; then
    print -u2 "no-job-word: $ALLOW:$ln: want PATH:REGEX  # WHY, got: $raw"; exit 2
  fi
  A_PATH+=("${entry%%:*}"); A_RE+=("${entry#*:}"); A_WHY+=("$why"); A_LINE+=($ln)
done < "$ALLOW"

# covered PATH TEXT: is TEXT, a line of PATH (or `<path>'), allowed?
covered() {
  local p=$1 text=$2 i
  for (( i = 1; i <= $#A_PATH; i++ )); do
    [[ $p == ${~A_PATH[i]} ]] || continue
    # Case-insensitive by lowering both: zsh's =~ is POSIX ERE (regcomp),
    # and a process per hit would make the gate slow.
    if [[ ${text:l} =~ ${A_RE[i]:l} ]]; then
      A_USED[$i]=1; return 0
    fi
  done
  return 1
}

typeset -ga BAD
local hit p rest n text
# Contents. -I is not used: a binary that matches is reported as one line.
while IFS= read -r hit; do
  if [[ $hit == 'Binary file '*' matches' ]]; then
    p=${${hit#Binary file }% matches}; text='<binary>'; n=0
  else
    p=${hit%%:*}; rest=${hit#*:}; n=${rest%%:*}; text=${rest#*:}
  fi
  covered "$p" "$text" || BAD+=("$p:$n: $text")
done < <(git -C "$WT" grep -n -i --untracked -e job 2>/dev/null)
# Paths.
while IFS= read -r p; do
  [[ ${p:l} == *job* ]] || continue
  covered "$p" "<path>" || BAD+=("$p: <path>")
done < <(git -C "$WT" ls-files -co --exclude-standard 2>/dev/null)

if (( verbose )); then
  local i
  for (( i = 1; i <= $#A_PATH; i++ )); do
    [[ -n ${A_USED[$i]-} ]] || print -r -- "no-job-word: unused allowlist line $A_LINE[i]: $A_PATH[i]:$A_RE[i]"
  done
fi

if (( $#BAD )); then
  print -rl -- "${BAD[@]}"
  print -u2 "no-job-word: $#BAD hit(s) of \`job' outside $ALLOW -- rename them (job -> task, or session for a running agent), or add a PATH:REGEX line with the reason the word stays"
  exit 1
fi
print -r -- "no-job-word: ok ($#A_PATH allowlist lines)"
exit 0
