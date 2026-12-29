#!/bin/sh
# Smoke test for bin/gpg-renew: verifies that gpg-renew switches gpg-agent to
# USE_TTY=1 during the renewal prompts and restores the caller's
# PINENTRY_USER_DATA (defaulting to USE_GUI=1 outside SSH) on exit, including
# on failure, without touching the real keyring or gpg-agent.

set -u

here=$(cd "$(dirname "$0")" && pwd)
gpg_renew="$here/../../bin/gpg-renew"

work=$(mktemp -d) || exit 1
trap 'command rm -rf "$work"' EXIT INT TERM

stub="$work/bin"
fake_home="$work/home"
mkdir -p "$stub" "$fake_home/.gnupg"
printf 'max-cache-ttl 86400\n' >"$fake_home/.gnupg/gpg-agent.conf"

for tool in awk cat date env head mkdir printf sed tr; do
    ln -s "$(command -v "$tool")" "$stub/$tool"
done

cat >"$stub/tty" <<'EOF'
#!/bin/sh
echo "/dev/ttys999"
EOF

cat >"$stub/git" <<'EOF'
#!/bin/sh
if [ "$1" = "config" ] && [ "$2" = "user.signingkey" ]; then
    echo "AABBCCDDEEFF00112233445566778899AABBCCDD!"
    exit 0
fi
exit 1
EOF

cat >"$stub/gpg" <<'EOF'
#!/bin/sh
case " $* " in
    *" --with-colons "*)
        printf 'fpr:::::::::AABBCCDDEEFF00112233445566778899AABBCCDD:\n'
        printf 'grp:::::::::1111222233334444555566667777888899990000:\n'
        exit 0 ;;
    *" --clearsign "*)
        cat >/dev/null
        [ "${STUB_SIGN_FAIL:-0}" = 1 ] && exit 2
        echo "signed"
        exit 0 ;;
esac
exit 99
EOF

cat >"$stub/gpg-connect-agent" <<'EOF'
#!/bin/sh
printf '%s | %s\n' "${PINENTRY_USER_DATA:-<unset>}" "$*" >>"$STUB_LOG"
case "$*" in
    *"keyinfo "*)
        printf 'S KEYINFO 1111222233334444555566667777888899990000 D - - 1 P - - -\nOK\n'
        ;;
    *)
        printf 'OK\n'
        ;;
esac
EOF

cat >"$stub/ssh" <<'EOF'
#!/bin/sh
echo "Hi user! You've successfully authenticated"
EOF

chmod +x "$stub/tty" "$stub/git" "$stub/gpg" "$stub/gpg-connect-agent" "$stub/ssh"

passed=0
failed=0
ok()  { passed=$((passed + 1)); printf 'ok %s\n' "$1"; }
bad() { failed=$((failed + 1)); printf 'FAIL %s\n' "$1"; }
same() {
    if [ "$2" = "$3" ]; then ok "$1"; else bad "$1: expected [$2], got [$3]"; fi
}

run_case() {
    : >"$work/agent.log"
    env -i HOME="$fake_home" PATH="$stub" STUB_LOG="$work/agent.log" "$@" \
        /bin/sh "$gpg_renew" >"$work/out" 2>&1
}

# 1. DRY=1 never touches gpg-agent.
run_case DRY=1 PINENTRY_USER_DATA=USE_GUI=1
same "DRY=1 exits 0" 0 "$?"
same "DRY=1 makes no gpg-connect-agent calls" "" "$(cat "$work/agent.log")"

# 2. Local shell with USE_GUI=1: prompts with USE_TTY=1, restores USE_GUI=1.
run_case SSH=0 PINENTRY_USER_DATA=USE_GUI=1
same "local USE_GUI=1 exits 0" 0 "$?"
first_upd=$(sed -n '/updatestartuptty/{p;q;}' "$work/agent.log")
last_upd=$(awk '/updatestartuptty/ { line = $0 } END { print line }' "$work/agent.log")
same "local USE_GUI=1: first updatestartuptty uses USE_TTY=1" "USE_TTY=1 | updatestartuptty /bye" "$first_upd"
same "local USE_GUI=1: final updatestartuptty restores USE_GUI=1" "USE_GUI=1 | --no-autostart updatestartuptty /bye" "$last_upd"

# 3. Local shell with PINENTRY_USER_DATA unset: restores USE_GUI=1.
run_case SSH=0
same "local unset PINENTRY_USER_DATA exits 0" 0 "$?"
last_upd=$(awk '/updatestartuptty/ { line = $0 } END { print line }' "$work/agent.log")
same "local unset PINENTRY_USER_DATA: restores USE_GUI=1" "USE_GUI=1 | --no-autostart updatestartuptty /bye" "$last_upd"

# 4. Signing failure still restores USE_GUI=1 via trap.
run_case SSH=0 STUB_SIGN_FAIL=1 PINENTRY_USER_DATA=USE_GUI=1
same "signing failure exits 1" 1 "$?"
last_upd=$(awk '/updatestartuptty/ { line = $0 } END { print line }' "$work/agent.log")
same "signing failure: still restores USE_GUI=1" "USE_GUI=1 | --no-autostart updatestartuptty /bye" "$last_upd"

# 5. SSH session with USE_TTY=1: keeps USE_TTY=1 on exit.
run_case SSH=0 SSH_CONNECTION="1.2.3.4 5555 5.6.7.8 22" PINENTRY_USER_DATA=USE_TTY=1
same "ssh USE_TTY=1 exits 0" 0 "$?"
last_upd=$(awk '/updatestartuptty/ { line = $0 } END { print line }' "$work/agent.log")
same "ssh USE_TTY=1: restores USE_TTY=1" "USE_TTY=1 | --no-autostart updatestartuptty /bye" "$last_upd"

printf '%s passed, %s failed\n' "$passed" "$failed"
[ "$failed" -eq 0 ]
