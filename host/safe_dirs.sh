#!/usr/bin/env bash
# Mark every folder under mods/ and games/ as a git safe.directory.
# Defaults to the SBZ server data directory; pass another base as the first argument.
# Safe to run again: folders already marked are not added twice.

BASE="${1:-/root/dev/docker/sbz_luanti_server/data}"
BASE=$(cd "$BASE" && pwd) || exit 1

for sub in mods games; do
    [ -d "$BASE/$sub" ] || continue
    for dir in "$BASE/$sub"/*/; do
        dir=${dir%/}
        [ -d "$dir" ] || continue
        # A link could point anywhere; don't extend trust through it.
        [ -L "$dir" ] && continue
        git config --global --get-all safe.directory | grep -qxF -- "$dir" && continue
        git config --global --add safe.directory "$dir"
    done
done
