#!/bin/sh
set -eu
root=$(CDPATH='' cd -- "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT HUP INT TERM
HOME=$tmp; export HOME
mkdir -p "$HOME/.ssh"
touch "$HOME/.ssh/id_ed25519" "$HOME/.ssh/id_ed25519_ds" "$HOME/.ssh/id_ed25519_ds.pub" "$HOME/.ssh/id_ed25519_bad-name" "$HOME/.ssh/id_ed25519_bad-name.pub"
printf 'Host special\n  User alice\n' > "$HOME/.ssh/config"
sh "$root/bin/setup-ssh-identities"
ssh -G -F "$HOME/.ssh/config" example 2>/dev/null > "$tmp/effective"
grep -qx 'identityfile ~/.ssh/id_ed25519' "$tmp/effective"
grep -qx 'identityfile ~/.ssh/id_ed25519_ds' "$tmp/effective"
! grep -q 'bad-name' "$tmp/effective"
cp "$HOME/.ssh/config" "$tmp/once"
sh "$root/bin/setup-ssh-identities"
cmp "$tmp/once" "$HOME/.ssh/config"
echo 'SSH identity smoke checks passed.'
