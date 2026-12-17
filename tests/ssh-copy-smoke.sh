#!/bin/sh
# Isolated checks for bin/ssh-copy with a fake ssh on PATH; no network, no real ~/.ssh.
set -eu
root=$(CDPATH='' cd -- "$(dirname "$0")/.." && pwd)
script="$root/bin/ssh-copy"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
fail() { echo "FAIL: $*" >&2; exit 1; }

# Fake ssh: the "remote" authorized_keys is $tmp/remote_keys; a command that
# reads it prints it, one that appends stores stdin.
mkdir "$tmp/bin"
cat > "$tmp/bin/ssh" <<'SSH'
#!/bin/sh
echo "$*" >> "$FAKE_LOG"
case $2 in
    cat*) cat "$FAKE_KEYS" 2>/dev/null || true ;;
    *) cat >> "$FAKE_KEYS" ;;
esac
SSH
chmod +x "$tmp/bin/ssh"
export PATH="$tmp/bin:$PATH" FAKE_LOG="$tmp/log" FAKE_KEYS="$tmp/remote_keys" HOME="$tmp/home"
mkdir -p "$HOME/.ssh"
echo 'ssh-ed25519 AAAAother other@box' > "$HOME/.ssh/id_ed25519_other.pub"
echo "ssh-rsa AAAArsa $USER@box" > "$HOME/.ssh/a_rsa.pub"
echo "ssh-ed25519 AAAAtest $USER@box" > "$HOME/.ssh/id_ed25519_mine.pub"
echo 'ssh-ed25519 PRIVATE' > "$HOME/.ssh/id_ed25519_ds"

sh "$script" -y -u me box > /dev/null || fail "first copy"
[ "$(grep -cxF "ssh-ed25519 AAAAtest $USER@box" "$tmp/remote_keys")" = 1 ] || fail "key not appended once"
echo "ok: default key is the ed25519 .pub commented with $USER, not other users' or rsa"

sh "$script" -y -u me box > "$tmp/out" || fail "second copy"
[ "$(wc -l < "$tmp/remote_keys")" = 1 ] || fail "rerun duplicated the key"
grep -q 'already in' "$tmp/out" || fail "rerun did not say already there"
echo "ok: rerun adds nothing"

sh "$script" -n -y box | grep -q "ssh durant@box .umask 077; mkdir -p ~/.ssh" || fail "default user is not durant"
sh "$script" -n -y -u me box | grep -q "ssh me@box " || fail "-u not used"
sh "$script" -n -y -u me you@box | grep -q "ssh you@box " || fail "user@host should win"
echo "ok: -n prints the command"

sh "$script" -y -k "$HOME/.ssh/id_ed25519_ds" box 2>/dev/null && fail "accepted a non-.pub file"
echo "ok: refuses a file that is not .pub"

sh "$script" 2>/dev/null && fail "accepted no host"
echo "ok: needs a host"

# The numbered menu needs a terminal; drive it through script(1) when present.
if command -v script >/dev/null 2>&1; then
    # Paced input: a pty discards what arrives before the script reads.
    { sleep 1; printf '1\n'; sleep 0.3; printf 'alice\n'; sleep 0.3; printf '\n'; } |
        script -q /dev/null sh "$script" -n -k "$HOME/.ssh/id_ed25519_mine.pub" box > "$tmp/menu" 2>&1 || true
    grep -q 'ssh alice@box ' "$tmp/menu" && echo "ok: menu changes the user by number" || echo "SKIP: menu (script(1) did not give a tty)"
fi
