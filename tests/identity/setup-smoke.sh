#!/usr/bin/env bash
# tests/identity/setup-smoke.sh -- smoke test for bin/setup-identity, the
# interactive step of docs/NEW_PERSON.md.
#
#   bash tests/identity/setup-smoke.sh      (make check-setup-identity-tests)
#
# What is measured is the effect, not the file text: after the script, git in
# that account commits as the new person and not as the repo's owner, ssh's
# github.com block names their key and bin/setup-github-ssh leaves it alone,
# and the inbound-key file says what bin/sshd-setup will authorize.
#
# Nothing real is touched.  HOME is a scratch directory; the "repo" is a
# scratch git repository holding copies of bin/setup-identity and .gitconfig,
# so the remotes the script changes are that copy's.  The question flow runs
# on a pseudo-terminal (python3's pty), because the script refuses to ask
# without one.

# The literal ~ is what ssh and git config hold, and what is compared against.
# shellcheck disable=SC2088
set -u

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
BASE="$(mktemp -d "${TMPDIR:-/tmp}/setup-identity-smoke.XXXXXX")"
trap 'command rm -rf -- "$BASE"' EXIT
# Run from the scratch directory, not from wherever the test was started: git
# looks for a repository around the current directory even for `config --file',
# and a worktree seen from the other machine of a shared checkout has a .git
# file that points nowhere (measured on minius, 2026-12-09).
cd "$BASE" || exit 1

FAILS=0; N=0; SKIPS=0
pass() { N=$((N + 1)); printf '  ok   %s\n' "$1"; }
fail() { N=$((N + 1)); FAILS=$((FAILS + 1)); printf '  FAIL %s\n' "$1"; }
skip() { SKIPS=$((SKIPS + 1)); printf '  SKIP %s\n' "$1"; }
assert() { local msg="$1"; shift; if "$@" >/dev/null 2>&1; then pass "$msg"; else fail "$msg"; fi; }
refute() { local msg="$1"; shift; if "$@" >/dev/null 2>&1; then fail "$msg"; else pass "$msg"; fi; }
has() { grep -qF -- "$1" <<<"$2"; }

OWNER_NAME="$(git config --file "$REPO/.gitconfig" user.name)"
OWNER_URL="https://github.com/owner/dot_files.git"

# new_account DIR: a fresh HOME with a copy of the repo's two files in
# ~/dot_files, a key pair that needs no ssh-keygen, and ~/.gitconfig as
# `make setup-gnupg' leaves it on macOS (an include of the tracked file).
new_account() {
    local home="$1"
    mkdir -p "$home/dot_files/bin" "$home/.ssh" "$home/work"
    cp "$REPO/bin/setup-identity" "$REPO/bin/check-identity" "$home/dot_files/bin/"
    cp "$REPO/.gitconfig" "$home/dot_files/.gitconfig"
    git -C "$home/dot_files" init -q
    git -C "$home/dot_files" remote add origin "$OWNER_URL"
    printf '[include]\n\tpath = ~/dot_files/.gitconfig\n' > "$home/.gitconfig"
    echo "PRIVATE" > "$home/.ssh/id_ed25519"
    echo "ssh-ed25519 AAAAFAKEKEYBODY0123456789 newcomer@laptop" > "$home/.ssh/id_ed25519.pub"
    git -C "$home/work" init -q
}
# as HOME COMMAND...: run in that account, with no system or inherited git config.
as() {
    local home="$1"; shift
    env -i HOME="$home" PATH="$PATH" GIT_CONFIG_NOSYSTEM=1 "$@"
}
identity() { as "$1" bash "$1/dot_files/bin/setup-identity" "${@:2}"; }
gitcfg() { as "$1" git -C "$1/work" config --get "$2"; }
# github_key HOME: the IdentityFile of the first Host github.com block.
github_key() {
    awk 'tolower($1) == "host" { inside = ($2 == "github.com") } inside && tolower($1) == "identityfile" { print $2; exit }' "$1/.ssh/config"
}

H="$BASE/alex"; new_account "$H"

# 1. Before anything: the account commits as the repo's owner.  This is the
# problem the script exists for.
assert "before: git in a new account is the repo owner"   test "$(gitcfg "$H" user.name)" = "$OWNER_NAME"
assert "… with the owner's signing turned on"             test "$(gitcfg "$H" commit.gpgsign)" = true
OUT="$(identity "$H" --show 2>&1)"
assert "--show says whose identity is in force"           has "the repo owner's ($OWNER_NAME" "$OUT"

# 2. Refusals write nothing.
OUT="$(identity "$H" </dev/null 2>&1)"; RC=$?
assert "without a terminal or --yes it refuses"           test $RC -ne 0
assert "… and says how to run it unattended"              has "pass --yes" "$OUT"
identity "$H" --yes --email alex@example.org >/dev/null 2>&1; RC=$?
assert "--yes with no name is refused"                    test $RC -ne 0
identity "$H" --yes --name "Alex Doe" --email not-an-address >/dev/null 2>&1; RC=$?
assert "an email without @ is refused"                    test $RC -ne 0
identity "$H" --yes --name "Alex Doe" --email alex@example.org --signing pgp >/dev/null 2>&1; RC=$?
assert "an unknown signing choice is refused"             test $RC -ne 0
identity "$H" --yes --name "Alex Doe" --email alex@example.org --inbound "$BASE/no-such.pub" >/dev/null 2>&1; RC=$?
assert "an inbound key file that does not exist is refused" test $RC -ne 0
identity "$H" --yes --name "Alex Doe" --email alex@example.org --github 'al ex' >/dev/null 2>&1; RC=$?
assert "a GitHub user with a space is refused"            test $RC -ne 0
refute "none of those wrote identity.conf"                test -e "$H/.config/git/identity.conf"
refute "… or touched ~/.ssh/config"                       test -e "$H/.ssh/config"

# 3. Name and email; signing defaults to none.
OUT="$(identity "$H" --yes --name "Alex Doe" --email alex@example.org 2>&1)"; RC=$?
assert "name and email: exit 0"                           test $RC -eq 0
assert "git now knows the new person"                     test "$(gitcfg "$H" user.name)" = "Alex Doe"
assert "… and their email"                                test "$(gitcfg "$H" user.email)" = "alex@example.org"
assert "… and does not sign with the owner's key"         test "$(gitcfg "$H" commit.gpgsign)" = false
as "$H" git -C "$H/work" commit -q --allow-empty -m first >/dev/null 2>&1; RC=$?
assert "a commit in that account succeeds"                test $RC -eq 0
assert "… authored by them"                               test "$(git -C "$H/work" log -1 --format='%an <%ae>')" = "Alex Doe <alex@example.org>"
assert "the next step shows the public key to paste"      has "ssh-ed25519 AAAAFAKEKEYBODY0123456789 newcomer@laptop" "$OUT"
assert "the tracked .gitconfig is as it was"              cmp -s "$REPO/.gitconfig" "$H/dot_files/.gitconfig"

# 4. github.com uses their key, and the repo's own ssh setup leaves it alone.
assert "Host github.com names their key"                  test "$(github_key "$H")" = "~/.ssh/id_ed25519"
identity "$H" --yes >/dev/null 2>&1
assert "a re-run does not add the block twice"            test "$(grep -c '^Host github.com$' "$H/.ssh/config")" -eq 1
assert "… and keeps the name it was given before"         test "$(gitcfg "$H" user.name)" = "Alex Doe"
as "$H" sh "$REPO/bin/setup-github-ssh" >/dev/null 2>&1
assert "after bin/setup-github-ssh it is still their key" test "$(github_key "$H")" = "~/.ssh/id_ed25519"
assert "… in the one block"                               test "$(grep -c '^Host github.com$' "$H/.ssh/config")" -eq 1

# The other order: make all ran first, so the owner's block is there already.
H2="$BASE/blake"; new_account "$H2"
as "$H2" sh "$REPO/bin/setup-github-ssh" >/dev/null 2>&1
BEFORE="$(cat "$H2/.ssh/config")"
OUT="$(identity "$H2" --yes --name "Blake Roe" --email blake@example.org 2>&1)"
assert "an existing Host github.com is left alone"        test "$(cat "$H2/.ssh/config")" = "$BEFORE"
assert "… and the mismatch is reported"                   has "is left alone; its IdentityFile is ~/.ssh/id_ed25519_ds" "$OUT"

# 5. Signing choices, and changing one's mind.
identity "$H" --yes --signing gpg:0xABCDEF0123456789 >/dev/null 2>&1
assert "gpg:KEYID sets that key"                          test "$(gitcfg "$H" user.signingkey)" = "0xABCDEF0123456789"
assert "… and turns signing on"                           test "$(gitcfg "$H" commit.gpgsign)" = true
identity "$H" --yes --signing none >/dev/null 2>&1
assert "back to none turns it off"                        test "$(gitcfg "$H" commit.gpgsign)" = false
refute "… and leaves no key of theirs in identity.conf"   grep -q signingkey "$H/.config/git/identity.conf"
identity "$H" --yes --signing ssh >/dev/null 2>&1
assert "ssh signs with the public half of their key"      test "$(gitcfg "$H" user.signingkey)" = "~/.ssh/id_ed25519.pub"
assert "… in ssh format"                                  test "$(gitcfg "$H" gpg.format)" = ssh
if command -v ssh-keygen >/dev/null 2>&1; then
    command rm -f -- "$H/.ssh/id_ed25519" "$H/.ssh/id_ed25519.pub"
    ssh-keygen -q -t ed25519 -N '' -C alex@example.org -f "$H/.ssh/id_ed25519" >/dev/null 2>&1
    as "$H" git -C "$H/work" commit -q --allow-empty -m signed >/dev/null 2>&1; RC=$?
    assert "a commit signed that way succeeds"            test $RC -eq 0
    assert "… and carries an SSH signature"               grep -q 'BEGIN SSH SIGNATURE' <<<"$(git -C "$H/work" cat-file commit HEAD)"
else
    skip "a real ssh-signed commit (no ssh-keygen here)"
fi

# 6. Who may log in.  Untouched, bin/sshd-setup authorizes the owner's key.
refute "unasked, the inbound-key file is not created"     test -e "$H/.config/dot_files/ssh-hub.pub"
identity "$H" --yes --inbound none >/dev/null 2>&1
assert "none: the file exists"                            test -f "$H/.config/dot_files/ssh-hub.pub"
refute "… and holds no key"                               grep -qE '^(ssh-|ecdsa-)' "$H/.config/dot_files/ssh-hub.pub"
echo "ssh-ed25519 AAAAOTHERMACHINE alex@desktop" > "$BASE/desktop.pub"
identity "$H" --yes --inbound "$BASE/desktop.pub" >/dev/null 2>&1
assert "a key file: that key is the one authorized"       grep -qxF "ssh-ed25519 AAAAOTHERMACHINE alex@desktop" "$H/.config/dot_files/ssh-hub.pub"
identity "$H" --yes >/dev/null 2>&1
assert "a re-run that does not mention it keeps it"       grep -qxF "ssh-ed25519 AAAAOTHERMACHINE alex@desktop" "$H/.config/dot_files/ssh-hub.pub"
identity "$H" --yes --inbound owner >/dev/null 2>&1
refute "owner: the file is removed again"                 test -e "$H/.config/dot_files/ssh-hub.pub"

# 7. A fork: origin becomes theirs, where they cloned from becomes upstream.
identity "$H" --yes --github alexdoe >/dev/null 2>&1
assert "origin is the fork"                               test "$(git -C "$H/dot_files" remote get-url origin)" = "git@github.com:alexdoe/dot_files.git"
assert "upstream is where the clone came from"            test "$(git -C "$H/dot_files" remote get-url upstream)" = "$OWNER_URL"
OUT="$(identity "$H" --yes --github alexdoe 2>&1)"
assert "a re-run says so and changes nothing"             has "origin is already your fork" "$OUT"
assert "… upstream included"                              test "$(git -C "$H/dot_files" remote get-url upstream)" = "$OWNER_URL"
OUT="$(identity "$H" --show 2>&1)"
assert "--show now names the person"                      has "git name      Alex Doe" "$OUT"

# 8. The question flow, on a pseudo-terminal.  A fake ssh-keygen stands in for
# the real one, which would ask for a passphrase on the terminal.
if command -v python3 >/dev/null 2>&1; then
    H3="$BASE/casey"; new_account "$H3"
    command rm -f -- "$H3/.ssh/id_ed25519" "$H3/.ssh/id_ed25519.pub"
    mkdir -p "$BASE/fakebin"
    cat > "$BASE/fakebin/ssh-keygen" <<FAKE
#!/bin/sh
echo "\$*" > "$BASE/keygen-args"
while [ \$# -gt 0 ]; do [ "\$1" = -f ] && file=\$2; shift; done
echo PRIVATE > "\$file"; echo "ssh-ed25519 AAAAGENERATED casey@example.org" > "\$file.pub"
FAKE
    chmod +x "$BASE/fakebin/ssh-keygen"
    cat > "$BASE/drive_terminal.py" <<'DRIVER'
"""Run argv[2:] on a pseudo-terminal, typing argv[1] at it; print what it showed."""
import os, pty, sys
pid, fd = pty.fork()
if pid == 0:
    os.execvp(sys.argv[2], sys.argv[2:])
os.write(fd, sys.argv[1].encode())
shown = b""
while True:
    try:
        data = os.read(fd, 4096)
    except OSError:
        break
    if not data:
        break
    shown += data
_, status = os.waitpid(pid, 0)
sys.stdout.write(shown.decode(errors="replace"))
sys.exit(os.waitstatus_to_exitcode(status))
DRIVER
    # name, email, key (default), signing (default), inbound (default), no fork
    ANSWERS=$'Casey Poe\ncasey@example.org\n\n\n\n\n'
    OUT="$(env -i HOME="$H3" PATH="$BASE/fakebin:$PATH" GIT_CONFIG_NOSYSTEM=1 \
           python3 "$BASE/drive_terminal.py" "$ANSWERS" bash "$H3/dot_files/bin/setup-identity" 2>&1)"; RC=$?
    assert "asked on a terminal, it exits 0"               test $RC -eq 0
    assert "… it asked all five questions"                 has "5/5" "$OUT"
    assert "… the typed name is the one git uses"          test "$(gitcfg "$H3" user.name)" = "Casey Poe"
    assert "… Enter for signing means none"                test "$(gitcfg "$H3" commit.gpgsign)" = false
    assert "… the missing key was created, with the email" has "-t ed25519 -C casey@example.org -f $H3/.ssh/id_ed25519" "$(cat "$BASE/keygen-args" 2>/dev/null)"
    assert "… and github.com uses it"                      test "$(github_key "$H3")" = "~/.ssh/id_ed25519"
    assert "… Enter for the SSH login means no key"        test -f "$H3/.config/dot_files/ssh-hub.pub"
    refute "… and none is in the file"                     grep -qE '^(ssh-|ecdsa-)' "$H3/.config/dot_files/ssh-hub.pub"
    assert "… with no GitHub user, origin is untouched"    test "$(git -C "$H3/dot_files" remote get-url origin)" = "$OWNER_URL"
    H5="$BASE/keys"; new_account "$H5"
    mv "$H5/.ssh/id_ed25519" "$H5/.ssh/id_ed25519_alpha"
    mv "$H5/.ssh/id_ed25519.pub" "$H5/.ssh/id_ed25519_alpha.pub"
    echo PRIVATE > "$H5/.ssh/id_ed25519_work"
    echo "ssh-ed25519 AAAAWORK work@example.org" > "$H5/.ssh/id_ed25519_work.pub"
    echo "ssh-ed25519 AAAAORPHAN orphan@example.org" > "$H5/.ssh/orphan.pub"
    ANSWERS=$'Key User\nkey@example.org\n9\n2\nssh\n\n\n'
    OUT="$(env -i HOME="$H5" PATH="$BASE/fakebin:$PATH" GIT_CONFIG_NOSYSTEM=1 \
           python3 "$BASE/drive_terminal.py" "$ANSWERS" bash "$H5/dot_files/bin/setup-identity" 2>&1)"; RC=$?
    assert "numbered key selection exits 0"               test $RC -eq 0
    assert "… lists suffixed keys"                         has '2) ~/.ssh/id_ed25519_work' "$OUT"
    assert "… rejects an out-of-range number"              has 'Choose a listed number' "$OUT"
    refute "… omits public keys without a private key"    has 'orphan' "$OUT"
    assert "… uses the chosen key for GitHub"             test "$(github_key "$H5")" = '~/.ssh/id_ed25519_work'
    assert "… uses the chosen key for signing"            test "$(gitcfg "$H5" user.signingkey)" = '~/.ssh/id_ed25519_work.pub'
    printf '  note the questions, as the terminal showed them:\n'
    printf '%s\n' "$OUT" | tr -d '\r' | sed -n '1,22p' | sed 's/^/       | /'
else
    skip "the question flow (no python3 here)"
fi

# 9. The stop in front of make all (bin/check-identity).  An account that has
# not run setup-identity and is not the owner's is refused; each sign of the
# owner, and a run of setup-identity, lets it through.
guard() { as "$1" env ${2:+"$2"} sh "$1/dot_files/bin/check-identity"; }
H4="$BASE/drew"; new_account "$H4"
OUT="$(guard "$H4" 2>&1)"; RC=$?
assert "a new account that has said nothing is stopped"   test $RC -eq 1
assert "… and sent to setup-identity"                     has "$H4/dot_files/bin/setup-identity" "$OUT"
assert "… with the reason"                                has "committing under the owner's name" "$OUT"
assert "… and the owner's way through"                    has "make all DOTFILES_OWNER=1" "$OUT"
refute "… having written nothing"                         test -e "$H4/.config"
OUT="$(guard "$H4" DOTFILES_OWNER=1 2>&1)"; RC=$?
assert "DOTFILES_OWNER lets the owner through"            test $RC -eq 0
mkdir -p "$H4/dot_files/espanso/private" && : > "$H4/dot_files/espanso/private/.git"
OUT="$(guard "$H4" 2>&1)"; RC=$?
assert "a checked-out private submodule marks the owner"  test $RC -eq 0
assert "… and it says which"                              has "private submodule espanso/private" "$OUT"
command rm -f -- "$H4/dot_files/espanso/private/.git"
mkdir -p "$H4/dot_files/claude"
guard "$H4" >/dev/null 2>&1; RC=$?
assert "an empty submodule directory does not"            test $RC -eq 1
git -C "$H4/dot_files" remote set-url origin "git@github.com-ds:owner/dot_files.git"
guard "$H4" >/dev/null 2>&1; RC=$?
assert "a clone through the github.com-ds alias marks the owner" test $RC -eq 0
git -C "$H4/dot_files" remote set-url origin "git@github.com:someone/dot_files.git"
guard "$H4" >/dev/null 2>&1; RC=$?
assert "a plain github.com ssh clone does not"            test $RC -eq 1
identity "$H4" --yes --name "Drew Poe" --email drew@example.org >/dev/null 2>&1
OUT="$(guard "$H4" 2>&1)"; RC=$?
assert "after setup-identity the account is let through"  test $RC -eq 0
assert "… named as that person"                           has "Drew Poe <drew@example.org>" "$OUT"
# The wiring: setup-non-guix-links runs the guard before its first link.
if command -v make >/dev/null 2>&1; then
    PLAN="$(make -C "$REPO" -n setup-non-guix-links FORCE_NATIVE=1 2>/dev/null)"
    GUARD_AT="$(grep -n 'bin/check-identity' <<<"$PLAN" | head -n 1 | cut -d: -f1)"
    LINK_AT="$(grep -n 'bin/link-dotfile' <<<"$PLAN" | head -n 1 | cut -d: -f1)"
    assert "setup-non-guix-links runs the guard"            test -n "$GUARD_AT"
    assert "… before it links anything"                   test "${GUARD_AT:-999999}" -lt "${LINK_AT:-0}"
    refute "… and make apply-guix-packages does not run it"             grep -q 'bin/check-identity' <<<"$(make -C "$REPO" -n apply-guix-packages 2>/dev/null)"
else
    skip "the Makefile wiring (no make on PATH)"
fi

printf 'setup-identity-smoke: %d/%d passed, %d skipped\n' "$((N - FAILS))" "$N" "$SKIPS"
[ "$FAILS" -eq 0 ]
