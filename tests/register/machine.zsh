#!/usr/bin/env zsh
# Checklist output, resumable state file, and --run (make setup-machine) tests
# with live host/network/command execution stubbed out.
set -euo pipefail
root=${0:A:h:h:h}
script=$root/bin/register-machine
fail=0
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

base=(env
    REGISTER_SKIP_NET=1
    REGISTER_SKIP_GPG=1
    REGISTER_SKIP_SYSTEM=1
    REGISTER_SKIP_EXPERIMENTAL=1
    REGISTER_SKIP_RADICLE=1
    REGISTER_HOOKS_OK=1
    REGISTER_HOST=framepop
    REGISTER_OS=Linux
    REGISTER_NO_STATE=1
    REGISTER_NATIVE_BIN="$tmp/no-bin"
    REGISTER_GUIX_HOME="$tmp/no-guix-home"
    REGISTER_SKILLS_DIR="$tmp/no-skills"
)

run() {
    local name=$1 expect=$2
    shift 2
    local out rc=0
    out=$("${base[@]}" REGISTER_DF_AVAIL_K=$((20 * 1024 * 1024)) "$script" "$@" 2>&1) || rc=$?
    if [[ $rc != $expect ]]; then
        print -u2 "FAIL $name: exit $rc, wanted $expect"
        print -u2 "$out"
        fail=1
        return
    fi
    REPLY=$out
    print "ok $name"
}

# 1. Native role names setup-non-guix
run 'native names setup-non-guix' 0 --role native
[[ $REPLY == *'Next: make setup-non-guix'* && $REPLY == *'Role: native'* && $REPLY == *'mr-clone NAME'* ]] || {
    print -u2 'FAIL native body'
    print -u2 "$REPLY"
    fail=1
}
print 'ok native body'

# 2. Foreign role WITHOUT Guix installed tells you to install Guix first
out=$("${base[@]}" REGISTER_DF_AVAIL_K=$((20 * 1024 * 1024)) REGISTER_GUIX_STATE=no-guix "$script" --role foreign 2>&1)
[[ $out == *'Guix is not installed'* && $out == *'Next: bash bin/seed-linux'* ]] || {
    print -u2 'FAIL foreign without guix should point to seed-linux'
    print -u2 "$out"
    fail=1
}
print 'ok foreign missing guix points to seed-linux'

# 3. Foreign role WITH Guix installed but Guix Home not applied points to apply-guix-packages
small=$("${base[@]}" REGISTER_DF_AVAIL_K=1024 REGISTER_GUIX_STATE=ok "$script" --role foreign 2>&1) || true
[[ $small == *'make setup-non-guix'* && $small == *'Next: make apply-guix-packages'* ]] || {
    print -u2 'FAIL small-disk foreign still shows both facts'
    print -u2 "$small"
    fail=1
}
print 'ok small disk + foreign with guix'

# 4. Foreign role with Guix Home applied + on PATH, keyd missing -> Next: sudo make setup-keyd
fake_home=$tmp/guix-home-profile
touch "$fake_home"
out=$(env \
    REGISTER_SKIP_NET=1 \
    REGISTER_SKIP_GPG=1 \
    REGISTER_SKIP_EXPERIMENTAL=1 \
    REGISTER_SKIP_RADICLE=1 \
    REGISTER_HOOKS_OK=1 \
    REGISTER_HOST=framepop \
    REGISTER_OS=Linux \
    REGISTER_FLAVOR=desktop \
    REGISTER_NO_STATE=1 \
    REGISTER_DF_AVAIL_K=$((20 * 1024 * 1024)) \
    REGISTER_GUIX_STATE=ok \
    REGISTER_GUIX_HOME="$fake_home" \
    REGISTER_GUIX_HOME_ON_PATH=1 \
    REGISTER_KEYD_CONF="$tmp/no-keyd" \
    REGISTER_LOCALE_OK=1 \
    REGISTER_TZ_ZONE=America/New_York \
    REGISTER_SKILLS_DIR="$tmp/no-skills" \
    "$script" --role foreign 2>&1)
[[ $out == *'keyd'*'MISSING sudo make setup-keyd'* && $out == *'Next: sudo make setup-keyd'* ]] || {
    print -u2 'FAIL foreign manual step keyd should be Next'
    print -u2 "$out"
    fail=1
}
print 'ok foreign manual step keyd'

# 5. State file is written and subsequent run resumes without --role
state_file=$tmp/register-dominpop.md
out1=$(env \
    REGISTER_SKIP_NET=1 \
    REGISTER_SKIP_GPG=1 \
    REGISTER_SKIP_SYSTEM=1 \
    REGISTER_SKIP_EXPERIMENTAL=1 \
    REGISTER_SKIP_RADICLE=1 \
    REGISTER_HOOKS_OK=1 \
    REGISTER_HOST=dominpop \
    REGISTER_OS=Linux \
    REGISTER_DF_AVAIL_K=$((20 * 1024 * 1024)) \
    REGISTER_GUIX_STATE=ok \
    REGISTER_GUIX_HOME="$tmp/no-guix-home" \
    REGISTER_SKILLS_DIR="$tmp/no-skills" \
    "$script" --role foreign --state-file "$state_file" 2>&1)
[[ -f $state_file && $out1 == *"Saved: $state_file"* ]] || {
    print -u2 'FAIL state file not saved'
    print -u2 "$out1"
    fail=1
}
out2=$(env \
    REGISTER_SKIP_NET=1 \
    REGISTER_SKIP_GPG=1 \
    REGISTER_SKIP_SYSTEM=1 \
    REGISTER_SKIP_EXPERIMENTAL=1 \
    REGISTER_SKIP_RADICLE=1 \
    REGISTER_HOOKS_OK=1 \
    REGISTER_HOST=dominpop \
    REGISTER_OS=Linux \
    REGISTER_DF_AVAIL_K=$((20 * 1024 * 1024)) \
    REGISTER_GUIX_STATE=ok \
    REGISTER_GUIX_HOME="$tmp/no-guix-home" \
    REGISTER_SKILLS_DIR="$tmp/no-skills" \
    "$script" --state-file "$state_file" </dev/null 2>&1)
[[ $out2 == *"Resumed: $state_file"* && $out2 == *'Role: foreign'* && $out2 == *'Next: make apply-guix-packages'* ]] || {
    print -u2 'FAIL resume from state file'
    print -u2 "$out2"
    fail=1
}
print 'ok resumable state file'

# 6. Experimental cloud failure runs last and never blocks Next or exits non-zero
cloud_state=$tmp/register-cloud-fail.md
out_cloud=$(env \
    REGISTER_SKIP_NET=1 \
    REGISTER_SKIP_GPG=1 \
    REGISTER_SKIP_SYSTEM=1 \
    REGISTER_SKIP_RADICLE=1 \
    REGISTER_HOOKS_OK=1 \
    REGISTER_HOST=framepop \
    REGISTER_OS=Linux \
    REGISTER_DF_AVAIL_K=$((20 * 1024 * 1024)) \
    REGISTER_GUIX_STATE=ok \
    REGISTER_GUIX_HOME="$fake_home" \
    REGISTER_GUIX_HOME_ON_PATH=1 \
    REGISTER_SKILLS_DIR="$tmp/no-skills" \
    REGISTER_CLOUD_STATE=fail \
    "$script" --role foreign --state-file "$cloud_state" 2>&1)
[[ $out_cloud == *'Next: make setup-machine'* \
   && $out_cloud == *'Experimental (non-blocking):'* \
   && $out_cloud == *'cloud dirs'*'non-blocking'* \
   && $(cat "$cloud_state") == *'## Experimental (non-blocking)'* ]] || {
    print -u2 'FAIL experimental cloud section should be non-blocking at the end'
    print -u2 "$out_cloud"
    fail=1
}
print 'ok experimental cloud section is non-blocking'

# 7. --run mode (make setup-machine) pauses for re-login after applying Guix Home
runner=$tmp/fake-runner.sh
log1=$tmp/run1.log
cat > "$runner" <<'EOF'
#!/usr/bin/env bash
printf '%s: %s\n' "$1" "${*:2}" >> "$RUNNER_LOG"
[[ "${RUNNER_FAIL_ON:-}" == "$1" ]] && exit 1
exit 0
EOF
chmod +x "$runner"

run_state=$tmp/run-dominpop.md
out_run1=$(env \
    RUNNER_LOG="$log1" \
    REGISTER_RUNNER="$runner" \
    REGISTER_SKIP_NET=1 \
    REGISTER_SKIP_GPG=1 \
    REGISTER_HOOKS_OK=0 \
    REGISTER_HOST=dominpop \
    REGISTER_OS=Linux \
    REGISTER_FLAVOR=desktop \
    REGISTER_DF_AVAIL_K=$((20 * 1024 * 1024)) \
    REGISTER_GUIX_STATE=no-guix \
    REGISTER_GUIX_HOME="$tmp/no-guix-home" \
    REGISTER_GUIX_HOME_ON_PATH=0 \
    REGISTER_SKILLS_DIR="$tmp/no-skills" \
    "$script" --run --role foreign --state-file "$run_state" 2>&1)
calls1=$(cat "$log1")
[[ $calls1 == *'hooks: make -C'*'setup-hooks'* \
   && $calls1 == *'guix: sudo bash'*'guix-install.sh'* \
   && $calls1 == *'guix home: make -C'*'apply-guix-packages'* \
   && $out_run1 == *'Paused: Guix Home applied'* ]] || {
    print -u2 'FAIL --run should install guix, apply guix home, then pause for re-login'
    print -u2 "calls:\n$calls1"
    print -u2 "out:\n$out_run1"
    fail=1
}
print 'ok --run installs guix, applies home, pauses for re-login'

# 8. --run mode resumed after re-login runs all remaining applicable setup-* targets
#    and NEVER runs setup-identity, wrong-OS targets, or setup-cloud-dirs
log2=$tmp/run2.log
out_run2=$(env \
    RUNNER_LOG="$log2" \
    REGISTER_RUNNER="$runner" \
    REGISTER_SKIP_NET=1 \
    REGISTER_SKIP_GPG=1 \
    REGISTER_HOOKS_OK=1 \
    REGISTER_HOST=dominpop \
    REGISTER_OS=Linux \
    REGISTER_FLAVOR=desktop \
    REGISTER_DF_AVAIL_K=$((20 * 1024 * 1024)) \
    REGISTER_GUIX_STATE=ok \
    REGISTER_GUIX_HOME="$fake_home" \
    REGISTER_GUIX_HOME_ON_PATH=1 \
    REGISTER_KEYD_CONF="$tmp/no-keyd" \
    REGISTER_LOCALE_OK=0 \
    REGISTER_TZ_ZONE=UTC \
    REGISTER_SKILLS_DIR="$tmp/no-skills" \
    REGISTER_RADICLE_OK=0 \
    REGISTER_CLOUD_STATE=fail \
    "$script" --run --state-file "$run_state" </dev/null 2>&1)
calls2=$(cat "$log2")
[[ $calls2 == *'keyd: sudo make -C'*'setup-keyd'* \
   && $calls2 == *'locale: sudo make -C'*'setup-locale'* \
   && $calls2 == *'timezone: sudo make -C'*'setup-timezone'* \
   && $calls2 == *'agent skills: make -C'*'setup-agent-skills'* \
   && $calls2 == *'radicle: make -C'*'setup-radicle'* \
   && $calls2 != *'setup-identity'* \
   && $calls2 != *'setup-orbstack'* \
   && $calls2 != *'setup-cloud-dirs'* \
   && $out_run2 == *"Resumed: $run_state"* \
   && $out_run2 == *'Experimental (non-blocking):'* ]] || {
    print -u2 'FAIL --run resumed post-relogin steps'
    print -u2 "calls:\n$calls2"
    print -u2 "out:\n$out_run2"
    fail=1
}
print 'ok --run resumed runs applicable setup-* steps and skips unsafe/experimental'

# 9. --run mode stops on failure and saves resumable state
log3=$tmp/run3.log
fail_state=$tmp/run-fail.md
rc3=0
out_run3=$(env \
    RUNNER_LOG="$log3" \
    RUNNER_FAIL_ON=keyd \
    REGISTER_RUNNER="$runner" \
    REGISTER_SKIP_NET=1 \
    REGISTER_SKIP_GPG=1 \
    REGISTER_HOOKS_OK=1 \
    REGISTER_HOST=dominpop \
    REGISTER_OS=Linux \
    REGISTER_FLAVOR=desktop \
    REGISTER_DF_AVAIL_K=$((20 * 1024 * 1024)) \
    REGISTER_GUIX_STATE=ok \
    REGISTER_GUIX_HOME="$fake_home" \
    REGISTER_GUIX_HOME_ON_PATH=1 \
    REGISTER_KEYD_CONF="$tmp/no-keyd" \
    REGISTER_LOCALE_OK=0 \
    REGISTER_TZ_ZONE=America/New_York \
    REGISTER_SKILLS_DIR="$tmp/no-skills" \
    REGISTER_SKIP_RADICLE=1 \
    "$script" --run --role foreign --state-file "$fail_state" 2>&1) || rc3=$?
[[ $rc3 != 0 && -f $fail_state && $out_run3 == *'Stopped at keyd'* && $(cat "$log3") != *'setup-locale'* ]] || {
    print -u2 'FAIL --run should stop at failed step and save state'
    print -u2 "rc=$rc3\nout:\n$out_run3"
    fail=1
}
print 'ok --run stops on failure and saves state'

# 9b. --run mode with ssh-mesh ALLOW_UNREACHABLE=1 succeeds when offline hosts remain
#     and records the exact make setup-ssh-mesh HOSTS="..." reminder in state_file
mesh_runner=$tmp/mesh-runner.sh
cat > "$mesh_runner" <<'EOF'
#!/usr/bin/env bash
for arg in "$@"; do
    case $arg in
        PENDING_FILE=*) printf '%s' 'geeeks popowl barnowl' > "${arg#PENDING_FILE=}" ;;
    esac
done
exit 0
EOF
chmod +x "$mesh_runner"
mesh_state=$tmp/run-mesh.md
out_mesh=$(env \
    REGISTER_RUNNER="$mesh_runner" \
    REGISTER_SKIP_NET=1 \
    REGISTER_FORCE_SSH_MESH=1 \
    REGISTER_SKIP_GPG=1 \
    REGISTER_SKIP_SYSTEM=1 \
    REGISTER_SKIP_RADICLE=1 \
    REGISTER_HOOKS_OK=1 \
    REGISTER_HOST=dominpop \
    REGISTER_OS=Linux \
    REGISTER_DF_AVAIL_K=$((20 * 1024 * 1024)) \
    REGISTER_GUIX_STATE=ok \
    REGISTER_GUIX_HOME="$fake_home" \
    REGISTER_GUIX_HOME_ON_PATH=1 \
    REGISTER_SKILLS_DIR="$tmp/no-skills" \
    "$script" --run --role foreign --state-file "$mesh_state" 2>&1)
[[ $out_mesh == *'Next: make setup-ssh-mesh HOSTS="geeeks popowl barnowl"'* \
   && $(cat "$mesh_state") == *'- Next: `make setup-ssh-mesh HOSTS="geeeks popowl barnowl"`'* ]] || {
    print -u2 'FAIL --run should exit 0 and record offline ssh-mesh HOSTS reminder'
    print -u2 "$out_mesh"
    fail=1
}
print 'ok --run ssh-mesh records offline HOSTS reminder and exits 0'

# 10. Missing role without a state file exits non-zero
"${base[@]}" REGISTER_DF_AVAIL_K=$((20 * 1024 * 1024)) "$script" </dev/null >/dev/null 2>&1 && {
    print -u2 'FAIL missing role should exit'
    fail=1
} || print 'ok role required'

[[ $fail == 0 ]]
