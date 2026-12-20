#!/bin/sh
# Smoke test for bin/ensure-proton-and-espanso.sh.
#
# Drives the supervisor down every branch with stubbed ps, osascript, open,
# cat, and kill on a private PATH inside a mktemp -d. Never signals a real
# process, launches an app, or touches Proton Drive.

here=$(cd "$(dirname "$0")/../.." && pwd)
script="$here/bin/ensure-proton-and-espanso.sh"
tmp=$(mktemp -d) || exit 1
trap 'command rm -rf "$tmp"' EXIT INT TERM

pass=0
fail=0
ok() { pass=$((pass + 1)); echo "ok   $1"; }
bad() { fail=$((fail + 1)); echo "FAIL $1"; }

mkdir -p "$tmp/bin" "$tmp/home/Library/CloudStorage/ProtonDrive-test-folder/espanso/match"
ln -s "$tmp/home/Library/CloudStorage/ProtonDrive-test-folder/espanso" "$tmp/home/.espanso_config_link"
cat > "$tmp/home/.espanso_config_link/match/base.yml" <<'YAML'
matches:
  - trigger: ":hi"
    replace: "hello"
YAML

# Stubs
cat > "$tmp/bin/osascript" <<'EOF'
#!/bin/sh
printf '%s\n' "${STUB_PROTON_RUNNING:-true}"
EOF

cat > "$tmp/bin/ps" <<'EOF'
#!/bin/sh
printf '%s\n' "$STUB_PS"
EOF

cat > "$tmp/bin/open" <<'EOF'
#!/bin/sh
printf 'open %s\n' "$*" >> "$STUB_ACTIONS"
EOF

cat > "$tmp/bin/kill" <<'EOF'
#!/bin/sh
case "$1" in
  -0)
    shift
    case " ${STUB_IMMORTAL:-} " in
      *" $1 "*) exit 0 ;;
      *) exit 1 ;;
    esac ;;
  -9)
    printf 'kill %s\n' "$*" >> "$STUB_ACTIONS"
    exit 0 ;;
  *)
    printf 'kill %s\n' "$*" >> "$STUB_ACTIONS"
    exit 0 ;;
esac
EOF

cat > "$tmp/bin/cat" <<'EOF'
#!/bin/sh
if [ -n "${STUB_CAT_ERR:-}" ]; then
  printf '%s\n' "$STUB_CAT_ERR" >&2
  exit 1
fi
if [ "${STUB_CAT_EMPTY:-0}" = "1" ]; then
  exit 0
fi
exec /bin/cat "$@"
EOF

chmod +x "$tmp/bin/osascript" "$tmp/bin/ps" "$tmp/bin/open" "$tmp/bin/kill" "$tmp/bin/cat"

run_case() {
    name=$1; shift
    actions="$tmp/$name.actions"
    : > "$actions"
    env PATH="$tmp/bin:/usr/bin:/bin" \
        HOME="$tmp/home" \
        ESPANSO_UID=502 \
        ESPANSO_KILL_BIN="$tmp/bin/kill" \
        ESPANSO_KILL_WAIT=1 \
        ESPANSO_HYDRATE_SLEEP=0 \
        STUB_ACTIONS="$actions" \
        "$@" /bin/bash "$script" > "$tmp/$name.out" 2>&1
    echo $? > "$tmp/$name.rc"
}

expect_contains() {
    file=$1 label=$2 pattern=$3
    if grep -Fq -- "$pattern" "$file"; then ok "$label"
    else bad "$label (missing: $pattern)"; sed 's/^/     | /' "$file"; fi
}

expect_not_contains() {
    file=$1 label=$2 pattern=$3
    if grep -Fq -- "$pattern" "$file"; then bad "$label (unexpected: $pattern)"; sed 's/^/     | /' "$file"
    else ok "$label"; fi
}

# 1. Healthy Espanso (newer than WindowServer and MenuBarAgent)
run_case healthy STUB_PS="35164 88 02-23:53:24 /System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer
35184 502 02-23:53:23 /System/Library/CoreServices/loginwindow.app/Contents/MacOS/loginwindow
55528 502 02-21:33:33 /System/Library/CoreServices/MenuBarAgent.app/Contents/MacOS/MenuBarAgent
70606 502 01:16 /Applications/Espanso.app/Contents/MacOS/espanso daemon
70607 502 01:16 /Applications/Espanso.app/Contents/MacOS/espanso worker --monitor-daemon"
expect_contains "$tmp/healthy.out" "healthy: logs already running" "Espanso already running"
expect_not_contains "$tmp/healthy.actions" "healthy: does not kill" "kill "
expect_not_contains "$tmp/healthy.actions" "healthy: does not open" "open "

# 2. Espanso not running -> launches Espanso
run_case missing STUB_PS="35164 88 02-23:53:24 /System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer
55528 502 02-21:33:33 /System/Library/CoreServices/MenuBarAgent.app/Contents/MacOS/MenuBarAgent"
expect_contains "$tmp/missing.out" "missing: launches Espanso" "Launching Espanso"
expect_contains "$tmp/missing.actions" "missing: runs open -a Espanso" "open -a Espanso"
expect_not_contains "$tmp/missing.actions" "missing: does not kill" "kill "

# 3. Stale Espanso predating MenuBarAgent/WindowServer -> kills stale PIDs and relaunches
run_case stale STUB_PS="35164 88 02-23:53:24 /System/Library/PrivateFrameworks/SkyLight.framework/Resources/WindowServer
35184 502 02-23:53:23 /System/Library/CoreServices/loginwindow.app/Contents/MacOS/loginwindow
55528 502 02-21:33:33 /System/Library/CoreServices/MenuBarAgent.app/Contents/MacOS/MenuBarAgent
71643 502 04-00:10:00 /Applications/Espanso.app/Contents/MacOS/espanso daemon
71650 502 04-00:10:00 /Applications/Espanso.app/Contents/MacOS/espanso worker --monitor-daemon"
expect_contains "$tmp/stale.out" "stale: logs predates MenuBarAgent" "predates current MenuBarAgent"
expect_contains "$tmp/stale.actions" "stale: kills stale PIDs" "kill 71643 71650"
expect_contains "$tmp/stale.actions" "stale: relaunches Espanso" "open -a Espanso"

# 4. Login-time startup race within 60s grace window -> does NOT restart
run_case grace STUB_PS="55528 502 02:00 /System/Library/CoreServices/MenuBarAgent.app/Contents/MacOS/MenuBarAgent
70606 502 02:10 /Applications/Espanso.app/Contents/MacOS/espanso daemon
70607 502 02:10 /Applications/Espanso.app/Contents/MacOS/espanso worker --monitor-daemon"
expect_contains "$tmp/grace.out" "grace: stays running" "Espanso already running"
expect_not_contains "$tmp/grace.actions" "grace: does not kill" "kill "

# 5. Unhealthy Espanso (daemon alive, worker missing, age >= 30s) -> kills and relaunches
run_case no_worker STUB_PS="55528 502 05:00 /System/Library/CoreServices/MenuBarAgent.app/Contents/MacOS/MenuBarAgent
70606 502 01:00 /Applications/Espanso.app/Contents/MacOS/espanso daemon"
expect_contains "$tmp/no_worker.out" "no_worker: logs unhealthy" "Espanso is unhealthy (daemon=1, worker=0"
expect_contains "$tmp/no_worker.actions" "no_worker: kills daemon" "kill 70606"
expect_contains "$tmp/no_worker.actions" "no_worker: relaunches Espanso" "open -a Espanso"

# 6. Fresh startup (daemon alive, worker not up yet, age < 30s) -> waits
run_case starting STUB_PS="55528 502 05:00 /System/Library/CoreServices/MenuBarAgent.app/Contents/MacOS/MenuBarAgent
70606 502 00:05 /Applications/Espanso.app/Contents/MacOS/espanso daemon"
expect_contains "$tmp/starting.out" "starting: waits for startup" "Espanso is starting up"
expect_not_contains "$tmp/starting.actions" "starting: does not kill" "kill "
expect_not_contains "$tmp/starting.actions" "starting: does not open" "open "

# 7. Another user's Espanso running (Fast User Switching) -> launches current user's Espanso
run_case other_user STUB_PS="55528 502 05:00 /System/Library/CoreServices/MenuBarAgent.app/Contents/MacOS/MenuBarAgent
90001 501 01:00 /Applications/Espanso.app/Contents/MacOS/espanso daemon
90002 501 01:00 /Applications/Espanso.app/Contents/MacOS/espanso worker --monitor-daemon"
expect_contains "$tmp/other_user.out" "other_user: launches Espanso" "Launching Espanso"
expect_contains "$tmp/other_user.actions" "other_user: runs open -a Espanso" "open -a Espanso"
expect_not_contains "$tmp/other_user.actions" "other_user: does not kill other user" "kill "

# 8. TCC Operation not permitted under launchd -> warns and STILL launches Espanso
run_case tcc STUB_PS="55528 502 05:00 /System/Library/CoreServices/MenuBarAgent.app/Contents/MacOS/MenuBarAgent" \
    STUB_CAT_ERR="cat: $tmp/home/.espanso_config_link/match/base.yml: Operation not permitted"
expect_contains "$tmp/tcc.out" "tcc: logs TCC warning" "WARNING: cannot read"
expect_contains "$tmp/tcc.out" "tcc: explains launch anyway" "launching Espanso anyway"
expect_contains "$tmp/tcc.actions" "tcc: still launches Espanso" "open -a Espanso"

# 9. Empty / dataless base.yml -> waits without launching
run_case dataless STUB_PS="55528 502 05:00 /System/Library/CoreServices/MenuBarAgent.app/Contents/MacOS/MenuBarAgent" \
    STUB_CAT_EMPTY=1
expect_contains "$tmp/dataless.out" "dataless: logs placeholder" "empty or dataless placeholder"
expect_not_contains "$tmp/dataless.actions" "dataless: does not launch" "open "

# 10. Stale Espanso that ignores SIGTERM -> falls back to SIGKILL and relaunches
run_case sigkill STUB_PS="55528 502 01:00 /System/Library/CoreServices/MenuBarAgent.app/Contents/MacOS/MenuBarAgent
71643 502 05:00 /Applications/Espanso.app/Contents/MacOS/espanso daemon
71650 502 05:00 /Applications/Espanso.app/Contents/MacOS/espanso worker --monitor-daemon" \
    STUB_IMMORTAL="71643"
expect_contains "$tmp/sigkill.out" "sigkill: logs SIGKILL fallback" "sending SIGKILL"
expect_contains "$tmp/sigkill.actions" "sigkill: sends SIGTERM first" "kill 71643 71650"
expect_contains "$tmp/sigkill.actions" "sigkill: sends SIGKILL fallback" "kill -9 71643 71650"
expect_contains "$tmp/sigkill.actions" "sigkill: relaunches Espanso" "open -a Espanso"

# 11. Invalid YAML -> logs warning and still launches Espanso
printf 'matches:\n  - trigger: [unterminated\n' > "$tmp/home/.espanso_config_link/match/base.yml"
run_case bad_yaml STUB_PS="55528 502 05:00 /System/Library/CoreServices/MenuBarAgent.app/Contents/MacOS/MenuBarAgent"
expect_contains "$tmp/bad_yaml.out" "bad_yaml: logs YAML warning" "WARNING: base.yml has invalid YAML"
expect_contains "$tmp/bad_yaml.actions" "bad_yaml: still launches Espanso" "open -a Espanso"

echo "espanso-supervisor smoke: $pass ok, $fail failed"
[ "$fail" -eq 0 ]
