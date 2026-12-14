#!/usr/bin/env bash
# Smoke test for bin/setup-login-shell (make check-login-shell-tests).
# Fake chsh, sudo and apt-get record what they were asked; nothing changes.

set -u
here=$(cd "$(dirname "$0")" && pwd)
script=$here/../../bin/setup-login-shell
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
fails=0

ok()   { printf 'ok   %s\n' "$1"; }
fail() { printf 'FAIL %s\n' "$1"; fails=$((fails + 1)); }

# A "system" zsh outside $HOME, and a Guix-style one inside it.
mkdir -p "$tmp/sys/bin" "$tmp/home/.guix-home/profile/bin" "$tmp/fakebin"
printf '#!/bin/sh\n' > "$tmp/sys/bin/zsh"
cp "$tmp/sys/bin/zsh" "$tmp/home/.guix-home/profile/bin/zsh"
chmod +x "$tmp/sys/bin/zsh" "$tmp/home/.guix-home/profile/bin/zsh"

cat > "$tmp/fakebin/chsh" <<EOF
#!/bin/sh
echo "chsh \$*" >> "$tmp/log"
EOF
cat > "$tmp/fakebin/sudo" <<'EOF'
#!/bin/sh
exec "$@"
EOF
# apt-get "installs" zsh by listing the system zsh in the shells file.
cat > "$tmp/fakebin/apt-get" <<EOF
#!/bin/sh
echo "apt-get \$*" >> "$tmp/log"
echo "$tmp/sys/bin/zsh" >> "$tmp/shells"
EOF
chmod +x "$tmp/fakebin"/*

run() {  # run CURRENT [ARGS...]: setup-login-shell with the fakes
    local current=$1; shift
    : > "$tmp/log"
    HOME=$tmp/home PATH="$tmp/fakebin:/usr/bin:/bin" \
      SETUP_LOGIN_SHELL_SHELLS="$tmp/shells" SETUP_LOGIN_SHELL_CURRENT="$current" \
      SETUP_LOGIN_SHELL_GUIX_SYSTEM="$tmp/no-such-dir" \
      bash "$script" "$@" > "$tmp/out" 2>&1
}

# 1. Already a system zsh: nothing to do.
printf '/bin/bash\n%s\n' "$tmp/sys/bin/zsh" > "$tmp/shells"
run "$tmp/sys/bin/zsh"
[[ ! -s $tmp/log ]] && ok "system zsh already: no chsh" || fail "system zsh already: $(cat "$tmp/log")"

# 2. bash, with a system zsh listed: chsh to it.
run /bin/bash
[[ $(cat "$tmp/log") == "chsh -s $tmp/sys/bin/zsh" ]] && ok "bash -> listed zsh" || fail "bash -> listed zsh: $(cat "$tmp/log")"

# 3. Only Guix's zsh is listed: it is refused, apt installs one, chsh to that.
printf '/bin/bash\n%s\n' "$tmp/home/.guix-home/profile/bin/zsh" > "$tmp/shells"
run /bin/bash
if command grep -q '^apt-get install -y zsh$' "$tmp/log" \
   && command grep -q "^chsh -s $tmp/sys/bin/zsh\$" "$tmp/log"; then
    ok "guix-only zsh: apt install, then chsh to system zsh"
else
    fail "guix-only zsh: $(cat "$tmp/log")"
fi

# 4. A login shell under $HOME counts as wrong.
printf '/bin/bash\n%s\n' "$tmp/sys/bin/zsh" > "$tmp/shells"
run "$tmp/home/.guix-home/profile/bin/zsh"
[[ $(cat "$tmp/log") == "chsh -s $tmp/sys/bin/zsh" ]] && ok "guix-home login shell replaced" || fail "guix-home login shell: $(cat "$tmp/log")"

# 5. --check reports and changes nothing.
run /bin/bash --check; rc=$?
[[ $rc == 1 && ! -s $tmp/log ]] && ok "--check: exit 1, no chsh" || fail "--check: rc=$rc log=$(cat "$tmp/log")"
run "$tmp/sys/bin/zsh" --check; rc=$?
[[ $rc == 0 ]] && ok "--check on zsh: exit 0" || fail "--check on zsh: rc=$rc"

# 6. Guix System: left alone.
: > "$tmp/log"
HOME=$tmp/home PATH="$tmp/fakebin:/usr/bin:/bin" SETUP_LOGIN_SHELL_CURRENT=/bin/bash \
  SETUP_LOGIN_SHELL_GUIX_SYSTEM="$tmp" bash "$script" > "$tmp/out" 2>&1
[[ ! -s $tmp/log ]] && ok "Guix System: no chsh" || fail "Guix System: $(cat "$tmp/log")"

(( fails == 0 )) && echo "login-shell smoke: all passed" || { echo "login-shell smoke: $fails failed"; exit 1; }
