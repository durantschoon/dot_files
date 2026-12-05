#!/usr/bin/env bash
# seal.sh <stage-NN-FORECAST.md>
#
# Seals a branch forecast before its stage launches:
#   1. sha256 of the plaintext  -> <name>.sealed.sha256   (the commitment)
#   2. gzip -n | base64         -> <name>.sealed          (the opacity)
#   3. deletes the plaintext
# Commit the .sealed + .sha256 pair in the SAME commit as the stage prompt,
# BEFORE launching the executor. Unseal only after the merge verdict.
set -euo pipefail

src="${1:?usage: seal.sh <stage-NN-FORECAST.md>}"
[ -f "$src" ] || { echo "seal.sh: no such file: $src" >&2; exit 1; }

out="${src%.md}.sealed"
python3 -c 'import hashlib,sys; print(hashlib.sha256(open(sys.argv[1], "rb").read()).hexdigest())' \
  "$src" > "$out.sha256"
gzip -cn "$src" | base64 > "$out"
rm "$src"
echo "sealed: $out (+ .sha256); plaintext deleted"
