#!/usr/bin/env -S zsh -f
# -*- mode: sh; -*-
#
# tests/agent-skills/install-smoke.zsh -- hermetic tests for bin/skill-install.
#
#   zsh tests/agent-skills/install-smoke.zsh      (make check-agent-skills-tests)
#
# Scratch HOME, scratch --dest, scratch locks, and local bare fixture
# repositories standing in for the three allowed GitHub sources (reached
# through SKILL_INSTALL_TEST_BASE under SKILL_INSTALL_HARNESS).  No network: an
# unreachable proxy is exported, so a stray https fetch fails fast instead of
# reaching github.com.  A recording `git` shim first on PATH counts the
# installer's git calls.  Nothing under the real HOME is written; test 17
# checks the names under ~/.agents/skills and ~/.claude/skills, and the
# tracked lock, before and after.
#
# Exit status: 0 every assertion passed, 1 otherwise.

emulate -L zsh
setopt no_nomatch pipe_fail

typeset -g ROOT=${${0:A:h}:h:h}
typeset -g INSTALLER=$ROOT/bin/skill-install
typeset -g PY=python3
[[ -x /usr/bin/python3 ]] && PY=/usr/bin/python3
typeset -g REAL_GIT=${commands[git]}
typeset -g REAL_HOME=$HOME

# --- test 17, first half: live state, by checksum of names only -------------
live_sum() {
  {
    local d
    for d in $REAL_HOME/.agents/skills $REAL_HOME/.claude/skills; do
      print -r -- "== $d"
      [[ -d $d ]] && command ls -1A -- $d | LC_ALL=C sort
    done
    shasum < $ROOT/agents/skill-lock.json
  } | shasum
}
typeset -g LIVE_BEFORE=$(live_sum)

typeset -g T=$(mktemp -d "${TMPDIR:-/tmp}/agent-skills-smoke.XXXXXX")
trap 'rm -rf -- "$T"' EXIT
T=${T:A}

unset -m 'GIT_*'
unset INSTALL_AGENT_SKILLS SKILL_INSTALL_HARNESS SKILL_INSTALL_TEST_BASE SKILL_INSTALL_FAULT
unset no_proxy NO_PROXY
export http_proxy=http://127.0.0.1:9 https_proxy=http://127.0.0.1:9
export HTTP_PROXY=$http_proxy HTTPS_PROXY=$https_proxy ALL_PROXY=$http_proxy all_proxy=$http_proxy
export HOME=$T/home
mkdir -p $HOME

integer PASS=0 FAILS=0
typeset -ga FAILED
check() {           # check NAME COMMAND...
  local name=$1; shift
  if "$@" >/dev/null 2>&1; then
    (( PASS++ )); print -r -- "ok   - $name"
  else
    (( FAILS++ )); FAILED+=("$name"); print -r -- "FAIL - $name"
  fi
}

# --- fixture git: the test's own, clean configuration ----------------------
: > $T/fixture.gitconfig
fgit() {
  GIT_CONFIG_GLOBAL=$T/fixture.gitconfig GIT_CONFIG_NOSYSTEM=1 \
    $REAL_GIT -c user.name=fixture -c user.email=fixture@example.invalid \
    -c init.defaultBranch=main -c commit.gpgsign=false -c core.hooksPath=/dev/null "$@"
}
commit_all() { fgit -C $1 add -A && fgit -C $1 commit -q -m "$2" }
make_remote() {     # make_remote OWNER/REPO WORKDIR
  local bare=$T/remote/$1.git
  mkdir -p ${bare:h}
  fgit init -q --bare $bare
  fgit -C $bare config uploadpack.allowAnySHA1InWant true
  fgit -C $bare config uploadpack.allowFilter true
  fgit -C $2 push -q $bare main
  fgit -C $bare symbolic-ref HEAD refs/heads/main
}

# --- the recording shim ------------------------------------------------------
mkdir -p $T/shim
print -r -- "#!/bin/sh
printf '%s\n' \"\$*\" >> \"\$SKILL_SHIM_LOG\"
exec $REAL_GIT \"\$@\"" > $T/shim/git
chmod 755 $T/shim/git

typeset -g OUT RC
typeset -ga XENV
run() {             # run ARGS... -> OUT, RC; extra env in XENV
  : > $T/shim.log
  OUT=$(env SKILL_INSTALL_HARNESS=1 SKILL_INSTALL_TEST_BASE=file://$T/remote/ \
    SKILL_SHIM_LOG=$T/shim.log PATH=$T/shim:$PATH "${XENV[@]}" \
    $PY -I $INSTALLER "$@" 2>&1)
  RC=$?
  XENV=()
}
git_calls() { [[ -s $T/shim.log ]] && wc -l < $T/shim.log | tr -d ' ' || print 0 }
no_git() { [[ $(git_calls) == 0 ]] }
rc_is() { [[ $RC == $1 ]] }
has() { [[ $OUT == *"$1"* ]] }
hasline() { print -r -- "$OUT" | grep -Eq -- "$1" }
lacks() { [[ $OUT != *"$1"* ]] }
eq() { [[ $1 == $2 ]] }

# Checksum of a tree: paths, lstat modes, contents, link targets.
dirsum() {
  $PY -I -c '
import hashlib, os, sys
root = sys.argv[1]
h = hashlib.sha256()
if not os.path.lexists(root):
    print("absent"); sys.exit()
for d, dirs, files in os.walk(root):
    dirs.sort()
    for n in sorted(dirs + files):
        p = os.path.join(d, n); st = os.lstat(p)
        h.update(os.path.relpath(p, root).encode() + b"\0" + oct(st.st_mode).encode() + b"\0")
        if os.path.islink(p): h.update(os.readlink(p).encode())
        elif os.path.isfile(p): h.update(open(p, "rb").read())
print(h.hexdigest())' $1
}
# The installer's own pure-Python functions.
pymod() {
  $PY -I -c '
import importlib.machinery, importlib.util, sys
loader = importlib.machinery.SourceFileLoader("skill_install", sys.argv[1])
spec = importlib.util.spec_from_loader("skill_install", loader)
m = importlib.util.module_from_spec(spec); loader.exec_module(m)
exec(sys.argv[2])' $INSTALLER "$@"
}
tid() { pymod 'print(m.local_tree_id(sys.argv[3]))' $1 2>/dev/null }

# Lock writing.  entry KEY SOURCE SKILLPATH HASH [COMMIT] [TYPE] [URL]
entry() {
  local key=$1 src=$2 sp=$3 hash=$4 commit=${5-} type=${6:-github} url=${7:-https://github.com/$2.git}
  local c=
  [[ -n $commit ]] && c="\"commit\": \"$commit\", "
  print -r -- "\"$key\": {${c}\"skillFolderHash\": \"$hash\", \"skillPath\": \"$sp\", \"source\": \"$src\", \"sourceType\": \"$type\", \"sourceUrl\": \"$url\"}"
}
lockfile() {        # lockfile FILE ENTRY...
  local file=$1; shift
  print -r -- "{\"version\": 3, \"skills\": {${(j:, :)@}}}" > $file
}

BB=proggarapsody/bitbottle RP=runpod/runpod-plugins-official VS=vercel-labs/skills

# =============================================================================
# Fixtures
# =============================================================================
W1=$T/work/bitbottle; mkdir -p $W1; fgit init -q $W1
mkdir -p $W1/skills $W1/pack/alpha/nested/deep $W1/pack/alpha/a $W1/pack/order/a \
  $W1/pack/gamma $W1/pack/badlink $W1/pack/abslink $W1/pack/tamper
print -r -- "root skill" > $W1/skills/SKILL.md
print -r -- "notes" > $W1/skills/notes.md
A=$W1/pack/alpha
print -r -- "alpha skill" > $A/SKILL.md
print -r -- "#!/bin/sh
touch '$T/MARKER-run'" > $A/run.sh
chmod 755 $A/run.sh
ln -s SKILL.md $A/link
ln -s nested $A/dirlink
ln -s ../SKILL.md $A/nested/up
print -r -- "deep" > $A/nested/deep/file.txt
print -r -- "*.log" > $A/.gitignore
print -r -- "dash" > $A/a-b
print -r -- "dot" > $A/a.b
print -r -- "inner" > $A/a/c
print -n -- "x" > $W1/pack/order/a-b
print -n -- "z" > $W1/pack/order/a.b
print -n -- "y" > $W1/pack/order/a/c
G=$W1/pack/gamma
print -r -- "gamma skill" > $G/SKILL.md
print -r -- "* filter=mk
drop.txt export-ignore
subst.txt export-subst" > $G/.gitattributes
print -r -- "dropped by git archive" > $G/drop.txt
print -r -- 'commit $Format:%H$' > $G/subst.txt
print -r -- "badlink" > $W1/pack/badlink/SKILL.md
ln -s ../../outside $W1/pack/badlink/out
print -r -- "abslink" > $W1/pack/abslink/SKILL.md
ln -s /etc/hosts $W1/pack/abslink/abs
print -r -- "tamper" > $W1/pack/tamper/SKILL.md
# Symlink chains (attempt 2): containment after following the other links.
mkdir -p $W1/pack/chain/a/b $W1/pack/loop $W1/pack/inchain/sub $W1/pack/dangle
print -r -- "chain" > $W1/pack/chain/SKILL.md
ln -s ../.. $W1/pack/chain/a/b/x
ln -s a/b/x/../../outside $W1/pack/chain/y
print -r -- "loop" > $W1/pack/loop/SKILL.md
ln -s l2 $W1/pack/loop/l1
ln -s l1 $W1/pack/loop/l2
print -r -- "inchain" > $W1/pack/inchain/SKILL.md
print -r -- "real" > $W1/pack/inchain/real
ln -s ../real $W1/pack/inchain/sub/l1
ln -s l1 $W1/pack/inchain/sub/l2
print -r -- "dangle" > $W1/pack/dangle/SKILL.md
ln -s nothere/file $W1/pack/dangle/dang
commit_all $W1 "fixture one"
C1=$(fgit -C $W1 rev-parse HEAD)
H_ALPHA=$(fgit -C $W1 rev-parse HEAD:pack/alpha)
H_ROOT=$(fgit -C $W1 rev-parse HEAD:skills)
H_ORDER=$(fgit -C $W1 rev-parse HEAD:pack/order)
H_GAMMA=$(fgit -C $W1 rev-parse HEAD:pack/gamma)
H_BADLINK=$(fgit -C $W1 rev-parse HEAD:pack/badlink)
H_ABSLINK=$(fgit -C $W1 rev-parse HEAD:pack/abslink)
mkdir $A/emptydir            # untracked and empty: git ignores it, so must we
make_remote $BB $W1

# runpod: history walks (no commit in the lock).
W2=$T/work/runpod; mkdir -p $W2/plugins/x/skills/hist $W2/plugins/x/skills/merged; fgit init -q $W2
print -r -- "v1" > $W2/plugins/x/skills/hist/SKILL.md
print -r -- "base" > $W2/plugins/x/skills/merged/SKILL.md
commit_all $W2 "hist v1"
H_HIST1=$(fgit -C $W2 rev-parse HEAD:plugins/x/skills/hist)
print -r -- "v2" > $W2/plugins/x/skills/hist/SKILL.md
commit_all $W2 "hist v2"
fgit -C $W2 checkout -q -b side
print -r -- "side" > $W2/plugins/x/skills/merged/SKILL.md
commit_all $W2 "merged: side version"
SIDE=$(fgit -C $W2 rev-parse HEAD)
H_MERGED=$(fgit -C $W2 rev-parse HEAD:plugins/x/skills/merged)
fgit -C $W2 checkout -q main
fgit -C $W2 merge -q -s ours --no-edit side
print -r -- "later" > $W2/later.txt
commit_all $W2 "unrelated later commit"
make_remote $RP $W2

# vercel-labs: entries built with plumbing (no worktree involved).
W3=$T/work/vercel; mkdir -p $W3/skills/find; fgit init -q $W3
print -r -- "find" > $W3/skills/find/SKILL.md
commit_all $W3 "find"
blob() { print -rn -- "$1" | fgit -C $W3 hash-object -w --stdin }
B_SKILL=$(blob "plumbing skill")
fgit -C $W3 update-index --add --cacheinfo 100644,$B_SKILL,skills/glink/SKILL.md
fgit -C $W3 update-index --add --cacheinfo 160000,$C1,skills/glink/sub
fgit -C $W3 update-index --add --cacheinfo 100644,$B_SKILL,skills/case/SKILL.md
fgit -C $W3 update-index --add --cacheinfo 100644,$(blob one),skills/case/README.md
fgit -C $W3 update-index --add --cacheinfo 100644,$(blob two),skills/case/readme.md
fgit -C $W3 update-index --add --cacheinfo 100644,$B_SKILL,skills/many/SKILL.md
{ integer i; for (( i = 0; i < 2001; i++ )); do
    printf '100644 %s\tskills/many/f%04d\n' $B_SKILL $i; done } \
  | fgit -C $W3 update-index --index-info
head -c 22020096 /dev/zero > $T/big.bin
fgit -C $W3 update-index --add --cacheinfo 100644,$B_SKILL,skills/big/SKILL.md
fgit -C $W3 update-index --add --cacheinfo 100644,$(fgit -C $W3 hash-object -w $T/big.bin),skills/big/big.bin
fgit -C $W3 commit -q -m "plumbing fixtures"
C3=$(fgit -C $W3 rev-parse HEAD)
for n in glink case many big; do typeset -g H_${(U)n}=$(fgit -C $W3 rev-parse HEAD:skills/$n); done
make_remote $VS $W3

E_ALPHA=$(entry alpha $BB pack/alpha/SKILL.md $H_ALPHA $C1)

# =============================================================================
print "# 1. sources"
run sources
check "1 sources prints exactly the three allowed sources" \
  eq "$OUT" $'proggarapsody/bitbottle\nrunpod/runpod-plugins-official\nvercel-labs/skills'

# =============================================================================
print "# 2. plan on correct copies"
D2=$T/c2/skills; mkdir -p $D2
cp -R $A $D2/alpha; cp -R $W1/skills $D2/rootskill
lockfile $T/c2.lock "$E_ALPHA" "$(entry rootskill $BB skills/SKILL.md $H_ROOT $C1)"
S2=$(dirsum $T/c2); L2=$(shasum < $T/c2.lock)
run plan --lock $T/c2.lock --dest $D2
check "2 plan: every entry ok" hasline '^alpha +ok$'
check "2 plan: rootskill ok" hasline '^rootskill +ok$'
check "2 plan: exit 0" rc_is 0
check "2 plan: --dest unchanged" eq "$(dirsum $T/c2)" $S2
check "2 plan: lock unchanged" eq "$(shasum < $T/c2.lock)" $L2
check "2 plan: git never called" no_git

# =============================================================================
print "# 3. plan classifies"
D3=$T/c3/skills; mkdir -p $D3
cp -R $A $D3/alpha; cp -R $A $D3/alpha2; cp -R $A $D3/alpha3; mkdir $D3/stray
print -r -- "local edit" >> $D3/alpha2/SKILL.md
chmod +x $D3/alpha3/SKILL.md
lockfile $T/c3.lock "$E_ALPHA" "$(entry alpha2 $BB pack/alpha/SKILL.md $H_ALPHA $C1)" \
  "$(entry alpha3 $BB pack/alpha/SKILL.md $H_ALPHA $C1)" "$(entry beta $BB pack/alpha/SKILL.md $H_ALPHA $C1)"
run plan --lock $T/c3.lock --dest $D3
check "3 plan: unchanged copy is ok" hasline '^alpha +ok$'
check "3 plan: absent skill is missing" hasline '^beta +missing$'
check "3 plan: changed file is differs" hasline '^alpha2 +differs'
check "3 plan: executable bit alone is differs" hasline '^alpha3 +differs'
check "3 plan: stray folder is not in lock" hasline '^stray +not in lock$'
check "3 plan: exit 1 when anything differs" rc_is 1
check "3 plan: git never called" no_git

# =============================================================================
print "# 4. tree ids in plain Python"
check "4 local_tree_id equals git (exec, symlinks, dir symlink, nested, .gitignore, empty dir)" \
  eq "$(tid $A)" $H_ALPHA
check "4 local_tree_id equals git for the a-b / a.b / a/ ordering" eq "$(tid $W1/pack/order)" $H_ORDER
check "4 tree_id_from_files equals git for the a-b / a.b / a/ ordering" eq "$(pymod '
print(m.tree_id_from_files({b"a-b": ("100644", b"x"), b"a.b": ("100644", b"z"), b"a/c": ("100644", b"y")}))' 2>/dev/null)" $H_ORDER
check "4 control: plain name order gives a different id (the case is real)" eq "$(pymod '
import hashlib
sub = m.tree_id([("100644", b"c", m.blob_id(b"y"))])
ents = sorted([("100644", b"a-b", m.blob_id(b"x")), ("100644", b"a.b", m.blob_id(b"z")), ("40000", b"a", sub)], key=lambda e: e[1])
body = b"".join(e[0].encode() + b" " + e[1] + b"\0" + bytes.fromhex(e[2]) for e in ents)
print("differs" if hashlib.sha1(b"tree %d\0" % len(body) + body).hexdigest() != sys.argv[3] else "same")' $H_ORDER 2>/dev/null)" differs
check "4 tree_id of nothing is git's empty tree" eq "$(pymod 'print(m.tree_id([]))' 2>/dev/null)" \
  $(fgit hash-object -t tree /dev/null)

# =============================================================================
print "# 5. apply a pinned skill"
D5=$T/c5/skills
lockfile $T/c5.lock "$E_ALPHA"
# Modes must be forced whatever the umask: 077 would strip 0644 to 0600, and
# 000 would leave a 0666 creation mode group-writable.
umask_old=$(umask)
umask 000; run apply --lock $T/c5.lock --dest $T/c5u/skills
umask 077; run apply --lock $T/c5.lock --dest $D5
umask $umask_old
check "5 apply: installed" hasline '^alpha +installed$'
check "5 apply: exit 0" rc_is 0
check "5 apply: installed folder hashes to the lock" eq "$(tid $D5/alpha)" $H_ALPHA
check "5 apply: files are 0644 or 0755" eq "$(find $D5/alpha -type f ! -perm 644 ! -perm 755 2>&1)" ""
check "5 apply: run.sh is 0755" eq "$(find $D5/alpha/run.sh -perm 755 2>&1)" $D5/alpha/run.sh
check "5 apply: directories are 0755" eq "$(find $D5/alpha -type d ! -perm 755 2>&1)" ""
check "5 apply: nothing group-writable (umask 000)" eq "$(find $T/c5u/skills/alpha ! -type l -perm -020 2>&1)" ""
check "5 apply: files 0644 or 0755 under umask 000 too" eq "$(find $T/c5u/skills/alpha -type f ! -perm 644 ! -perm 755 2>&1)" ""
check "5 apply: symlinks kept as links" eq "$(readlink $D5/alpha/dirlink 2>&1)" nested
check "5 apply: prints the skill-audit note" has "bin/skill-audit check"
check "5 apply: no staging left behind" eq "$(command ls -A $T/c5/.skill-install/stage 2>&1)" ""
check "5 apply: nothing scratch inside --dest" eq "$(command ls -A $D5 2>&1)" alpha

# =============================================================================
print "# 6. apply with no commit: history walk"
check "6 control: default history simplification hides the side commit" \
  eq "$(fgit -C $T/remote/$RP.git log --format=%H -- plugins/x/skills/merged | grep -c $SIDE)" 0
check "6 control: --full-history shows it" \
  eq "$(fgit -C $T/remote/$RP.git log --full-history --format=%H -- plugins/x/skills/merged | grep -c $SIDE)" 1
D6=$T/c6/skills
lockfile $T/c6.lock "$(entry hist $RP plugins/x/skills/hist/SKILL.md $H_HIST1)" \
  "$(entry merged $RP plugins/x/skills/merged/SKILL.md $H_MERGED)"
run apply --lock $T/c6.lock --dest $D6
check "6 apply: older of two commits installed" hasline '^hist +installed$'
check "6 apply: it is the matching (older) content" eq "$(cat $D6/hist/SKILL.md 2>&1)" v1
check "6 apply: hist hashes to the lock" eq "$(tid $D6/hist)" $H_HIST1
check "6 apply: commit behind a merge found" hasline '^merged +installed$'
check "6 apply: merged content is the side version" eq "$(cat $D6/merged/SKILL.md 2>&1)" side
check "6 apply: exit 0" rc_is 0

# =============================================================================
print "# 7. the install folder is the lock key"
D7=$T/c7/skills
lockfile $T/c7.lock "$(entry bitbottle $BB skills/SKILL.md $H_ROOT $C1)" \
  "$(entry synced $BB skills/SKILL.md $H_ROOT $C1)" "$(entry agent-templates $BB skills/SKILL.md $H_ROOT $C1)"
run apply --lock $T/c7.lock --dest $D7
check "7 skills/SKILL.md installs as <dest>/<key>" eq "$(tid $D7/bitbottle)" $H_ROOT
check "7 no folder named after skillPath's directory" eq "$(command ls -A $D7 2>&1)" bitbottle
check "7 key synced refused" hasline '^synced +refused: name is skipped by bin/skill-audit$'
check "7 key agent-templates refused" hasline '^agent-templates +refused: name is skipped by bin/skill-audit$'
check "7 exit 1" rc_is 1

# =============================================================================
print "# 8. idempotence"
S8=$(dirsum $T/c6)
run apply --lock $T/c6.lock --dest $D6
check "8 second apply: all ok" hasline '^hist +ok$'
check "8 second apply: exit 0" rc_is 0
check "8 second apply: nothing changed" eq "$(dirsum $T/c6)" $S8
check "8 second apply: git never called" no_git

# =============================================================================
print "# 9. refusals"
Z=0000000000000000000000000000000000000000
D9=$T/c9/skills
lockfile $T/c9.lock "$E_ALPHA" \
  "$(entry badsrc evil/repo pack/alpha/SKILL.md $H_ALPHA $C1)" \
  "$(entry badurl $BB pack/alpha/SKILL.md $H_ALPHA $C1 github https://github.com/evil/bitbottle.git)" \
  "$(entry badtype $BB pack/alpha/SKILL.md $H_ALPHA $C1 git)" \
  "$(entry dotdot $BB pack/../pack/alpha/SKILL.md $H_ALPHA $C1)" \
  "$(entry absolute $BB /pack/alpha/SKILL.md $H_ALPHA $C1)" \
  "$(entry dash $BB pack/-alpha/SKILL.md $H_ALPHA $C1)" \
  "$(entry notskill $BB pack/alpha/README.md $H_ALPHA $C1)" \
  "$(entry Bad_Key $BB pack/alpha/SKILL.md $H_ALPHA $C1)" \
  "$(entry nonhex $BB pack/alpha/SKILL.md ZZZ$H_ALPHA[4,-1] $C1)" \
  "$(entry nomatch $RP plugins/x/skills/hist/SKILL.md $Z)" \
  "$(entry tampered $BB pack/tamper/SKILL.md $H_ALPHA $C1)" \
  "$(entry glink $VS skills/glink/SKILL.md $H_GLINK $C3)" \
  "$(entry casecoll $VS skills/case/SKILL.md $H_CASE $C3)" \
  "$(entry many $VS skills/many/SKILL.md $H_MANY $C3)" \
  "$(entry big $VS skills/big/SKILL.md $H_BIG $C3)"
run apply --lock $T/c9.lock --dest $D9
print -r -- "$OUT" | sed 's/^/    | /'
check "9 good entry still installed" hasline '^alpha +installed$'
check "9 source not allowed" hasline '^badsrc +refused: source not in the allowed list$'
check "9 sourceUrl not exact" hasline '^badurl +refused: sourceUrl is not https://github.com/proggarapsody/bitbottle.git$'
check "9 sourceType not github" hasline '^badtype +refused: sourceType is not github$'
check "9 skillPath with .." hasline '^dotdot +refused: skillPath has a . or .. component$'
check "9 skillPath absolute" hasline '^absolute +refused: skillPath is absolute$'
check "9 skillPath component starting with -" hasline '^dash +refused: skillPath has a component starting with -$'
check "9 skillPath not ending /SKILL.md" hasline '^notskill +refused: skillPath does not end in /SKILL.md$'
check "9 bad key" hasline '^Bad_Key +refused: bad name'
check "9 non-hex hash" hasline '^nonhex +refused: skillFolderHash is not 40 lowercase hex$'
check "9 hash matching no commit" hasline '^nomatch +refused: no commit with this folder hash$'
check "9 tampered: commit tree differs from the lock" hasline '^tampered +refused: hash mismatch$'
check "9 gitlink entry" hasline '^glink +refused: unsupported entry'
check "9 case-colliding paths" hasline '^casecoll +refused: paths collide'
check "9 over the file-count cap" hasline '^many +refused: over the file-count cap'
check "9 over the size cap" hasline '^big +refused: over the size cap'
check "9 only the good entry is in --dest" eq "$(command ls -A $D9 2>&1)" alpha
check "9 exit 1" rc_is 1

# =============================================================================
print "# 10. refusal before any network contact"
lockfile $T/c10.lock "$(entry badsrc evil/repo pack/alpha/SKILL.md $H_ALPHA $C1)"
run apply --lock $T/c10.lock --dest $T/c10/skills
check "10 disallowed source refused" hasline '^badsrc +refused: source not in the allowed list$'
check "10 git never called" no_git
check "10 nothing created" eq "$(dirsum $T/c10)" absent

# =============================================================================
print "# 11. git isolation"
mkdir -p $T/home11
print -r -- "[url \"file://$T/missing-global/\"]
	insteadOf = https://github.com/proggarapsody/" > $T/home11/.gitconfig
HOSTILE=(HOME=$T/home11 GIT_CONFIG_COUNT=1
  GIT_CONFIG_KEY_0=url.file://$T/missing-env/.insteadOf GIT_CONFIG_VALUE_0=https://github.com/proggarapsody/)
check "11 control: the hostile env rule wins in plain git" \
  eval '! env ${HOSTILE[2,-1]} GIT_CONFIG_GLOBAL=/dev/null GIT_ALLOW_PROTOCOL=file $REAL_GIT -c url.file://$T/remote/.insteadOf=https://github.com/ ls-remote https://github.com/$BB.git'
check "11 control: the hostile ~/.gitconfig rule wins in plain git" \
  eval '! env HOME=$T/home11 GIT_ALLOW_PROTOCOL=file $REAL_GIT -c url.file://$T/remote/.insteadOf=https://github.com/ ls-remote https://github.com/$BB.git'
check "11 control: without them the harness rule reaches the fixture" \
  eval 'env GIT_CONFIG_GLOBAL=/dev/null GIT_ALLOW_PROTOCOL=file $REAL_GIT -c url.file://$T/remote/.insteadOf=https://github.com/ ls-remote https://github.com/$BB.git'
XENV=($HOSTILE)
run apply --lock $T/c5.lock --dest $T/c11/skills
check "11 install succeeds despite hostile insteadOf rules" hasline '^alpha +installed$'
check "11 installed content is the harness repository's" eq "$(tid $T/c11/skills/alpha)" $H_ALPHA

# =============================================================================
print "# 12. no filters, no attributes"
mkdir -p $T/home12
print -r -- "#!/bin/sh
touch '$T/MARKER-filter'
cat" > $T/mk.sh
chmod 755 $T/mk.sh
print -r -- "[filter \"mk\"]
	smudge = $T/mk.sh
	clean = $T/mk.sh" > $T/home12/.gitconfig
lockfile $T/c12.lock "$(entry gamma $BB pack/gamma/SKILL.md $H_GAMMA $C1)"
XENV=(HOME=$T/home12)
run apply --lock $T/c12.lock --dest $T/c12/skills
check "12 skill with filter/export attributes installs" hasline '^gamma +installed$'
check "12 hash matches" eq "$(tid $T/c12/skills/gamma)" $H_GAMMA
check "12 export-ignore file present" test -f $T/c12/skills/gamma/drop.txt
check "12 export-subst not applied" eq "$(cat $T/c12/skills/gamma/subst.txt 2>&1)" 'commit $Format:%H$'
check "12 the filter never ran" test ! -e $T/MARKER-filter
check "12 control: git archive with that HOME does run the filter" \
  eval 'env HOME=$T/home12 $REAL_GIT -C $T/remote/$BB.git archive $C1 pack/gamma >/dev/null 2>&1; test -e $T/MARKER-filter'
rm -f $T/MARKER-filter

# =============================================================================
print "# 13. nothing from a skill is executed"
check "13 run.sh was installed executable" test -x $D5/alpha/run.sh
check "13 the marker it would write never appeared" test ! -e $T/MARKER-run

# =============================================================================
print "# 14. symlinks"
lockfile $T/c14.lock "$(entry badlink $BB pack/badlink/SKILL.md $H_BADLINK $C1)" \
  "$(entry abslink $BB pack/abslink/SKILL.md $H_ABSLINK $C1)" "$E_ALPHA"
run apply --lock $T/c14.lock --dest $T/c14/skills
check "14 relative link leaving the folder refused" hasline '^badlink +refused: symlink points outside the folder'
check "14 absolute link refused" hasline '^abslink +refused: symlink points outside the folder'
check "14 links inside the folder kept" eq "$(readlink $T/c14/skills/alpha/nested/up 2>&1)" ../SKILL.md
check "14 and hash correctly" eq "$(tid $T/c14/skills/alpha)" $H_ALPHA
check "14 refused ones not installed" eq "$(command ls -A $T/c14/skills 2>&1)" alpha

# =============================================================================
print "# 15. make wiring"
mk() { (cd $ROOT && env "$@" 2>/dev/null) }
DRY_ON=$(mk make -n apply-guix-packages INSTALL_AGENT_SKILLS=1)
DRY_ENV=$(mk INSTALL_AGENT_SKILLS=1 make -n apply-guix-packages)
DRY_OFF=$(mk make -n apply-guix-packages)
order_ok() {   # skill-install appears, and before the last check-cloud-dirs call
  local text=$1 si cd
  si=$(print -r -- "$text" | grep -n 'bin/skill-install apply' | head -1 | cut -d: -f1)
  cd=$(print -r -- "$text" | grep -n -- '--no-print-directory check-cloud-dirs' | tail -1 | cut -d: -f1)
  [[ -n $si && -n $cd ]] && (( si < cd ))
}
check "15 make -n apply-guix-packages INSTALL_AGENT_SKILLS=1 runs the installer before check-cloud-dirs" order_ok "$DRY_ON"
check "15 INSTALL_AGENT_SKILLS=1 from the environment works too" order_ok "$DRY_ENV"
check "15 the hook names install-agent-skills" eval '[[ $DRY_ON == *"install-agent-skills"* ]]'
check "15 plain make -n apply-guix-packages contains no skill-install text" eval '[[ -n $DRY_OFF && $DRY_OFF != *skill-install* ]]'
check "15 make -n install-agent-skills runs <python> -I .../bin/skill-install apply" \
  eval 'mk make -n install-agent-skills | grep -Eq "^(/usr/bin/python3|python3) -I /.*/bin/skill-install apply\$"'

# =============================================================================
print "# 16. differs and --replace"
D16=$T/c16/skills
run apply --lock $T/c5.lock --dest $D16 >/dev/null
print -r -- "local edit" >> $D16/alpha/SKILL.md
S16=$(dirsum $D16)
run apply --lock $T/c5.lock --dest $D16
check "16 differs: left untouched and said so" hasline '^alpha +differs .*left untouched'
check "16 differs: --dest unchanged" eq "$(dirsum $D16)" $S16
check "16 differs: exit 1" rc_is 1
run apply --lock $T/c5.lock --dest $D16 --replace alpha
check "16 --replace: installed" hasline '^alpha +installed \(replaced'
check "16 --replace: verified copy in place" eq "$(tid $D16/alpha)" $H_ALPHA
check "16 --replace: old folder in .skill-install/backups/" \
  eval 'grep -q "local edit" $T/c16/.skill-install/backups/alpha-*/SKILL.md'
check "16 --replace: exit 0" rc_is 0
print -r -- "local edit two" >> $D16/alpha/SKILL.md
S16=$(dirsum $D16); B16=$(dirsum $T/c16/.skill-install/backups)
XENV=(SKILL_INSTALL_FAULT=after-backup)
run apply --lock $T/c5.lock --dest $D16 --replace alpha
check "16 after-backup fault: reported" hasline '^alpha +failed: .*old folder restored'
check "16 after-backup fault: --dest as before" eq "$(dirsum $D16)" $S16
check "16 after-backup fault: no extra backup left" eq "$(dirsum $T/c16/.skill-install/backups)" $B16
check "16 after-backup fault: exit 1" rc_is 1

# =============================================================================
print "# 18. atomicity and locking"
D18=$T/c18/skills; mkdir -p $D18
cp -R $W1/skills $D18/rootskill
lockfile $T/c18.lock "$E_ALPHA" "$(entry rootskill $BB skills/SKILL.md $H_ROOT $C1)"
S18=$(dirsum $D18)
XENV=(SKILL_INSTALL_FAULT=after-extract)
run apply --lock $T/c18.lock --dest $D18
check "18 after-extract fault: reported as failed" hasline '^alpha +failed: '
check "18 after-extract fault: --dest exactly as before" eq "$(dirsum $D18)" $S18
check "18 after-extract fault: no staging directory remains" eq "$(command ls -A $T/c18/.skill-install/stage 2>&1)" ""
check "18 after-extract fault: lock released" test ! -e $T/c18/.skill-install/lock
mkdir -p $T/c18/.skill-install/lock; print -r -- "$$ now" > $T/c18/.skill-install/lock/pid
run apply --lock $T/c18.lock --dest $D18
check "18 a live lock refuses a second run (exit 75)" rc_is 75
check "18 a live lock: nothing installed" eq "$(dirsum $D18)" $S18
check "18 a live lock is left in place" test -f $T/c18/.skill-install/lock/pid
sleep 0 & DEAD=$!; wait $DEAD
print -r -- "$DEAD then" > $T/c18/.skill-install/lock/pid
run apply --lock $T/c18.lock --dest $D18
check "18 a dead lock is removed with a note" has "removed a stale lock"
check "18 and the run proceeds" hasline '^alpha +installed$'
check "18 and exits 0" rc_is 0
check "18 lock released afterwards" test ! -e $T/c18/.skill-install/lock

# =============================================================================
print "# 19. --only and the harness guard"
D19=$T/c19/skills
lockfile $T/c19.lock "$E_ALPHA" "$(entry rootskill $BB skills/SKILL.md $H_ROOT $C1)"
run apply --lock $T/c19.lock --dest $D19 --only rootskill
check "19 --only limits the run" eval '[[ $OUT == *rootskill* && $OUT != *alpha* ]]'
check "19 --only installs only that one" eq "$(command ls -A $D19 2>&1)" rootskill
run plan --lock $T/c19.lock --dest $D19 --only nosuch
check "19 --only unknown name exits 64" rc_is 64
run apply --lock $T/c19.lock --dest $D19 --replace nosuch
check "19 --replace unknown name exits 64" rc_is 64
run plan --lock $T/c19.lock
check "19 harness without --dest: plan exits 64" rc_is 64
run apply --lock $T/c19.lock
check "19 harness without --dest: apply exits 64" rc_is 64
check "19 harness without --dest: scratch HOME untouched" test ! -e $HOME/.agents

# =============================================================================
print "# 20. plan against the real lock"
mkdir -p $T/c20/skills
run plan --lock $ROOT/agents/skill-lock.json --dest $T/c20/skills
check "20 real lock: 38 missing" eq "$(print -r -- "$OUT" | grep -Ec '^[a-z0-9._-]+ +missing$')" 38
check "20 real lock: exit 0" rc_is 0
check "20 real lock: --dest still empty" eq "$(command ls -A $T/c20 2>&1)" skills
check "20 real lock: git never called" no_git

# =============================================================================
print "# 21. --dest handling"
mkdir -p $T/c21/real/skills; ln -s real/skills $T/c21/link
run apply --lock $T/c5.lock --dest $T/c21/link
check "21 symlinked --dest: installs at the real path" eq "$(tid $T/c21/real/skills/alpha)" $H_ALPHA
check "21 symlinked --dest: staging beside the real path" test -d $T/c21/real/.skill-install
check "21 symlinked --dest: nothing beside the link" test ! -e $T/c21/.skill-install
run plan --lock $T/c5.lock --dest $T/c21/new/skills
check "21 plan on a missing --dest: missing" hasline '^alpha +missing$'
check "21 plan on a missing --dest: not created" test ! -e $T/c21/new
run apply --lock $T/c5.lock --dest $T/c21/new/skills
check "21 apply creates a missing --dest" eq "$(tid $T/c21/new/skills/alpha)" $H_ALPHA
mkdir -p $T/c21x/skills; S21=$(dirsum $T/c21x)
XENV=(SKILL_INSTALL_FAULT=cross-device)
run apply --lock $T/c5.lock --dest $T/c21x/skills
check "21 cross-device: refused" hasline '^alpha +refused: staging and --dest are on different filesystems$'
check "21 cross-device: nothing written" eq "$(dirsum $T/c21x)" $S21
check "21 cross-device: exit 1" rc_is 1
check "21 cross-device: git never called" no_git

# =============================================================================
print "# 22. full-match validation (attempt 2)"
# JSON escapes: the lock text carries a backslash-n, the parsed value a newline.
lockfile $T/c22a.lock "$(entry 'evil\n' $BB pack/alpha/SKILL.md $H_ALPHA $C1)"
run apply --lock $T/c22a.lock --dest $T/c22a/skills
check "22a key with a trailing newline refused" has "refused: bad name"
check "22a key with a trailing newline: nothing created" eq "$(dirsum $T/c22a)" absent
check "22a key with a trailing newline: exit 1" rc_is 1
check "22a key with a trailing newline: git never called" no_git
lockfile $T/c22b.lock "$(entry nlhash $BB pack/alpha/SKILL.md "$H_ALPHA\\n" $C1)" \
  "$(entry nlcommit $BB pack/alpha/SKILL.md $H_ALPHA "$C1\\n")"
run apply --lock $T/c22b.lock --dest $T/c22b/skills
check "22b hash with a trailing newline refused by validation" \
  hasline '^nlhash +refused: skillFolderHash (is not 40 lowercase hex|contains a newline or NUL)$'
check "22b commit with a trailing newline refused by validation" \
  hasline '^nlcommit +refused: commit (is not 40 lowercase hex|contains a newline or NUL)$'
check "22b both refused before git is called" no_git
check "22b nothing created" eq "$(dirsum $T/c22b)" absent

# =============================================================================
print "# 23. symlinks resolved after following the other links (attempt 2)"
D23=$T/c23/skills
lockfile $T/c23.lock \
  "$(entry chain $BB pack/chain/SKILL.md $(fgit -C $W1 rev-parse $C1:pack/chain) $C1)" \
  "$(entry loop $BB pack/loop/SKILL.md $(fgit -C $W1 rev-parse $C1:pack/loop) $C1)" \
  "$(entry inchain $BB pack/inchain/SKILL.md $(fgit -C $W1 rev-parse $C1:pack/inchain) $C1)" \
  "$(entry dangle $BB pack/dangle/SKILL.md $(fgit -C $W1 rev-parse $C1:pack/dangle) $C1)"
run apply --lock $T/c23.lock --dest $D23
check "23c chain escaping through another link refused" hasline '^chain +refused: symlink'
check "23d symlink loop refused" hasline '^loop +refused: symlink'
check "23c/d refused ones not installed" eval '[[ ! -e $D23/chain && ! -L $D23/chain && ! -e $D23/loop ]]'
check "23e in-folder chain installed" hasline '^inchain +installed$'
check "23e in-folder chain hashes to the lock" eq "$(tid $D23/inchain)" "$(fgit -C $W1 rev-parse $C1:pack/inchain)"
check "23e in-folder chain links kept" eval '[[ $(readlink $D23/inchain/sub/l2) == l1 && $(readlink $D23/inchain/sub/l1) == ../real ]]'
check "23f dangling in-folder link installed" hasline '^dangle +installed$'
check "23f dangling link kept" eq "$(readlink $D23/dangle/dang 2>&1)" nothere/file

# =============================================================================
print "# 17. no live state touched"
check "17 names under ~/.agents/skills and ~/.claude/skills, and the lock, unchanged" \
  eq "$(live_sum)" $LIVE_BEFORE

print ""
print "install-smoke: $PASS passed, $FAILS failed"
(( FAILS == 0 )) || { print -rl -- "failed:" "${FAILED[@]/#/  }"; exit 1 }
exit 0
