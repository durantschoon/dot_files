#!/usr/bin/env sh
# priority_roll.py -- moved to zefr (bin/priority_roll.py there); `zefr priority_roll.py` is the same command.
# This stub keeps the old path working for callers that name it
# (docs/zefr-manifest.tsv). With no zefr checkout it says how to get one (exit 69).
exec "$(cd "$(dirname "$0")" && pwd -P)/zefr" priority_roll.py "$@"
