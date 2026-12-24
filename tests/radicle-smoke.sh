#!/bin/sh
# Hermetic checks for Radicle service rendering and configuration.
set -eu

root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM

fail() {
    echo "radicle-smoke: $*" >&2
    exit 1
}

# 1. Template file exists
test -f "$root/system/systemd/radicle-node.service" || fail "systemd service template missing"

# 2. Template renders without unreplaced variables
node_bin="/usr/local/bin/radicle-node"
log_file="$tmp/node.log"
path_val="/usr/local/bin:/usr/bin:/bin"

rendered="$tmp/radicle-node.service"
sed -e "s|@RADICLE_NODE@|$node_bin|" \
    -e "s|@RADICLE_SERVICE@|$root/bin/radicle-node-service|" \
    -e "s|@PATH@|$path_val|" \
    -e "s|@LOG@|$log_file|" \
    "$root/system/systemd/radicle-node.service" > "$rendered"

grep -q "@RADICLE_NODE@" "$rendered" && fail "unrendered @RADICLE_NODE@"
grep -q "@PATH@" "$rendered" && fail "unrendered @PATH@"
grep -q "@LOG@" "$rendered" && fail "unrendered @LOG@"

grep -q "ExecStart=$root/bin/radicle-node-service /usr/local/bin/radicle-node --force" "$rendered" || fail "ExecStart mismatch"
grep -q "Environment=\"PATH=/usr/local/bin:/usr/bin:/bin\"" "$rendered" || fail "Environment PATH mismatch"
grep -q "StandardOutput=append:$tmp/node.log" "$rendered" || fail "StandardOutput mismatch"

# 3. Installer syntax check
bash -n "$root/bin/install-radicle.sh" || fail "install-radicle.sh syntax error"
bash -n "$root/bin/radicle-key-setup" || fail "radicle-key-setup syntax error"
sh -n "$root/bin/radicle-node-service" || fail "radicle-node-service syntax error"

# 4. setup-radicle creates a missing identity, starts the service once, and a
# following check-radicle passes without repeating either. Every command the
# three setup-radicle branches (launchd, Shepherd, systemd) and check-radicle
# call is stubbed in $tmp/bin: rad, herd, launchctl, systemctl, pgrep, pkill,
# ssh-keygen and git-remote-rad. The stubs are asserted first on PATH, and the
# launchctl stub refuses to bootstrap a plist outside the scratch home, because
# on 2026-12-07 an unstubbed launchctl on minius booted the live node out.
mkdir -p "$tmp/home/.radicle/keys" "$tmp/bin"
export RADICLE_SMOKE_HOME="$tmp/home"
export HOME="$tmp/home"
export PATH="$tmp/bin:$PATH"
cat > "$tmp/bin/rad" <<'EOF'
#!/bin/sh
case "$1 $2 $3" in
    'auth  ')
        touch "$RADICLE_SMOKE_HOME/.radicle/keys/radicle"
        echo auth >> "$RADICLE_SMOKE_HOME/calls"
        ;;
    'self --did ')
        test -f "$RADICLE_SMOKE_HOME/.radicle/keys/radicle" || exit 1
        echo did:key:test
        ;;
    'self --alias ') echo test ;;
    'node status --only') test -f "$RADICLE_SMOKE_HOME/running" ;;
    'node status ') test -f "$RADICLE_SMOKE_HOME/running" ;;
    'node stop ')
        rm -f "$RADICLE_SMOKE_HOME/running"
        echo stop >> "$RADICLE_SMOKE_HOME/calls"
        ;;
    '--version  ') echo radicle-test ;;
    *) exit 1 ;;
esac
EOF
cat > "$tmp/bin/herd" <<'EOF'
#!/bin/sh
case "$1 $2" in
    'status ') exit 0 ;;
    'status radicle-node')
        if test -f "$RADICLE_SMOKE_HOME/running"; then
            echo 'It is running since now'
        else
            echo 'It is stopped'
        fi
        ;;
    'restart radicle-node')
        touch "$RADICLE_SMOKE_HOME/running"
        echo start >> "$RADICLE_SMOKE_HOME/calls"
        ;;
    *) exit 1 ;;
esac
EOF
cat > "$tmp/bin/ssh-keygen" <<'EOF'
#!/bin/sh
exit 0
EOF
cat > "$tmp/bin/git-remote-rad" <<'EOF'
#!/bin/sh
exit 0
EOF
cat > "$tmp/bin/pgrep" <<'EOF'
#!/bin/sh
test -f "$RADICLE_SMOKE_HOME/running"
EOF
cat > "$tmp/bin/launchctl" <<'EOF'
#!/bin/sh
case "$1" in
    bootout) exit 0 ;;
    bootstrap)
        case "$3" in
            "$RADICLE_SMOKE_HOME"/*) ;;
            *)
                echo "radicle-smoke: launchctl bootstrap of a plist outside the scratch home: $3" >&2
                echo "bootstrap-outside $3" >> "$RADICLE_SMOKE_HOME/calls"
                exit 1
                ;;
        esac
        touch "$RADICLE_SMOKE_HOME/running"
        echo start >> "$RADICLE_SMOKE_HOME/calls"
        ;;
    print)
        test -f "$RADICLE_SMOKE_HOME/running" || exit 1
        echo 'state = running'
        ;;
    *) exit 1 ;;
esac
EOF
cat > "$tmp/bin/pkill" <<'EOF'
#!/bin/sh
echo pkill >> "$RADICLE_SMOKE_HOME/calls"
exit 0
EOF
cat > "$tmp/bin/systemctl" <<'EOF'
#!/bin/sh
case "$1 $2 $3 $4" in
    '--user daemon-reload  ') exit 0 ;;
    '--user enable --now radicle-node')
        touch "$RADICLE_SMOKE_HOME/running"
        echo start >> "$RADICLE_SMOKE_HOME/calls"
        ;;
    '--user is-active --quiet radicle-node') test -f "$RADICLE_SMOKE_HOME/running" ;;
    *) exit 1 ;;
esac
EOF
chmod +x "$tmp/bin/"*
# The stubs must be what runs. The Makefile prepends $(HOME)/.local/bin and
# $(HOME)/.radicle/bin for setup-radicle and check-radicle; HOME is the
# scratch home, where neither exists, so $tmp/bin stays first.
for name in rad herd launchctl pgrep pkill systemctl ssh-keygen git-remote-rad; do
    resolved=$(command -v "$name" || true)
    case "$resolved" in
        "$tmp/bin/"*) ;;
        *) fail "stub not first on PATH: $name -> $resolved" ;;
    esac
done
if ! make -s -C "$root" setup-radicle RADICLE_SKIP= RADICLE_NODE_BIN="$tmp/bin/radicle-node" > "$tmp/first-output"; then
    grep -q '^bootstrap-outside' "$tmp/home/calls" 2>/dev/null \
        && fail "launchctl bootstrap of a plist outside the scratch home: $(sed -n 's/^bootstrap-outside //p' "$tmp/home/calls")"
    fail "setup-radicle failed"
fi
test "$(cat "$tmp/home/calls")" = "$(printf 'auth\nstart')" || fail "setup-radicle did not authenticate and start exactly once"
# check-radicle is part of `make check`: it must pass on a healthy node and change nothing.
make -s -C "$root" check-radicle RADICLE_SKIP= RADICLE_NODE_BIN="$tmp/bin/radicle-node" > "$tmp/second-output" || fail "check-radicle failed on a healthy node"
test "$(cat "$tmp/home/calls")" = "$(printf 'auth\nstart')" || fail "check-radicle ran auth or start"

# 5. A protected key gets a clear terminal requirement without mutating it.
cat > "$tmp/bin/ssh-keygen" <<'EOF'
#!/bin/sh
exit 1
EOF
chmod +x "$tmp/bin/ssh-keygen"
if make -s -C "$root" setup-radicle RADICLE_SKIP= RADICLE_NODE_BIN="$tmp/bin/radicle-node" > "$tmp/encrypted-output" 2>&1 </dev/null; then
    fail "protected key unexpectedly passed setup without a credential"
fi
grep -q 'interactive terminal' "$tmp/encrypted-output" || fail "protected-key guidance missing"

# 6. The service wrapper supplies a saved passphrase only to the node process.
printf 'test passphrase\n' > "$tmp/home/.radicle/keys/radicle.passphrase"
chmod 600 "$tmp/home/.radicle/keys/radicle.passphrase"
cat > "$tmp/bin/fake-node" <<'EOF'
#!/bin/sh
test "$RAD_PASSPHRASE" = 'test passphrase'
EOF
chmod +x "$tmp/bin/fake-node"
"$root/bin/radicle-node-service" "$tmp/bin/fake-node" || fail "service wrapper did not provide passphrase"

# No recipe may reach pkill: the test never simulates a hand-started node.
! grep -qx pkill "$tmp/home/calls" || fail "a recipe ran pkill"

# 7. On orb-guix every Radicle target is a no-op that succeeds and calls nothing.
: > "$tmp/home/calls"
for target in setup-radicle check-radicle; do
    make -s -C "$root" "$target" RADICLE_SKIP=orb-guix RADICLE_NODE_BIN="$tmp/bin/radicle-node" > "$tmp/skip-output" 2>&1 </dev/null \
        || fail "$target failed under RADICLE_SKIP"
    grep -q 'skipped on orb-guix' "$tmp/skip-output" || fail "$target did not print the orb-guix skip"
done
test ! -s "$tmp/home/calls" || fail "RADICLE_SKIP still ran a Radicle command"

# 8. The offer to start a stopped node is armed only for a bare top-level
# `make check-radicle'; never with another goal, in a sub-make (setup-radicle,
# make check), or with RADICLE_OFFER_START=0. Read from the dry-run recipe.
offer() { make -n -k -C "$root" "$@" RADICLE_SKIP= 2>/dev/null | sed -n 's/.*\[ "\([01]\)" = 1 \] && \[ -t 0.*/\1/p' | head -n1; }
test "$(offer check-radicle)" = 1 || fail "bare check-radicle does not offer to start the node"
test "$(offer check-radicle check-shell)" = 0 || fail "check-radicle offers to start with another goal"
test "$(MAKELEVEL=1 offer check-radicle)" = 0 || fail "check-radicle offers to start in a sub-make"
test "$(offer check-radicle RADICLE_OFFER_START=0)" = 0 || fail "RADICLE_OFFER_START=0 does not turn the offer off"

echo "radicle-smoke: ok"
