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
echo 'ssh-ed25519 AAAAtest foo@bar' > "$HOME/.ssh/id_ed25519.pub"
echo 'ssh-ed25519 PRIVATE' > "$HOME/.ssh/id_ed25519"

sh "$script" me@box > /dev/null || fail "first copy"
[ "$(grep -cxF 'ssh-ed25519 AAAAtest foo@bar' "$tmp/remote_keys")" = 1 ] || fail "key not appended once"
echo "ok: appends the default key"

sh "$script" me@box > "$tmp/out" || fail "second copy"
[ "$(wc -l < "$tmp/remote_keys")" = 1 ] || fail "rerun duplicated the key"
grep -q 'already in' "$tmp/out" || fail "rerun did not say already there"
echo "ok: rerun adds nothing"

sh "$script" -n me@box | grep -q "umask 077; mkdir -p ~/.ssh" || fail "dry run text"
echo "ok: -n prints the command"

sh "$script" me@box "$HOME/.ssh/id_ed25519" 2>/dev/null && fail "accepted a non-.pub file"
echo "ok: refuses a file that is not .pub"

sh "$script" 2>/dev/null && fail "accepted no host"
echo "ok: needs a host"
