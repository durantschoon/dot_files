#!/usr/bin/env bash
# unseal.sh <stage-NN-FORECAST.sealed>
#
# Recovers the plaintext as stage-NN-FORECAST-RESOLVED.md, verifies it against
# the commitment hash made at seal time, and prints it. Hard-fails on mismatch.
# Run only AFTER the stage's merge (or abandon) verdict — never during review.
set -euo pipefail

sealed="${1:?usage: unseal.sh <stage-NN-FORECAST.sealed>}"
[ -f "$sealed" ] || { echo "unseal.sh: no such file: $sealed" >&2; exit 1; }
[ -f "$sealed.sha256" ] || { echo "unseal.sh: missing commitment $sealed.sha256" >&2; exit 1; }

plain="${sealed%.sealed}-RESOLVED.md"
python3 -c 'import base64,sys; sys.stdout.buffer.write(base64.b64decode(sys.stdin.read()))' \
  < "$sealed" | gzip -dc > "$plain"

expected="$(cat "$sealed.sha256")"
actual="$(python3 -c 'import hashlib,sys; print(hashlib.sha256(open(sys.argv[1], "rb").read()).hexdigest())' "$plain")"
if [ "$expected" != "$actual" ]; then
  echo "unseal.sh: HASH MISMATCH — recovered plaintext does not match the sealed commitment" >&2
  rm -f "$plain"
  exit 1
fi

echo "unsealed -> $plain (hash verified)"
cat "$plain"
