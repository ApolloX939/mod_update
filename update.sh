#!/bin/sh
# Usage: update.sh <mod_or_game_dir>
# Stashes local changes, fast-forward pulls, then pops the stash back.
# If the pull moved any submodules (games often have them), updates those too.
#
# Exit codes (read by init.lua), on top of common.sh's 2, 8, 9:
#   0  updated or already up to date, local changes (if any) restored
#   3  stash failed (nothing was changed)
#   4  pull failed (stash was popped back, tree is as it was)
#   5  pull succeeded but popping local changes collided;
#      rolled back to the original commit with local changes restored
#   6  pull failed AND restoring the stash failed
#   7  collision AND the rollback failed; local changes kept in the stash
#  10  pull and restore worked, but updating submodules failed

dir=$1

. "$(dirname "$0")/common.sh"

before_full=$(g rev-parse HEAD)
before=$(g rev-parse --short HEAD)
stashed=0

if [ -n "$(g status --porcelain)" ]; then
    echo "local changes found, stashing"
    g stash push -q --include-untracked -m "mod_update $(date -u +%Y-%m-%dT%H:%M:%SZ)" || {
        echo "git stash failed"
        exit 3
    }
    stashed=1
fi

if ! g pull -q --ff-only; then
    echo "git pull failed"
    if [ "$stashed" = 1 ]; then
        if ! g stash pop -q; then
            echo "restoring local changes failed; they are still in: $(g stash list -n 1)"
            exit 6
        fi
        echo "local changes restored"
    fi
    exit 4
fi

after=$(g rev-parse --short HEAD)
if [ "$before" = "$after" ]; then
    echo "already up to date ($after)"
else
    echo "updated $before -> $after"
    g log --oneline "$before..$after" | head -n 10
fi

if [ "$stashed" = 1 ]; then
    if ! g stash pop -q; then
        echo "COLLISION: local changes conflict with the update"
        g diff --name-only --diff-filter=U | sed 's/^/  conflict: /'
        # A PR applied with /update ... pr that has since been merged
        # collides with itself. Undoing it first fixes that.
        for f in "$store"/pr-*.patch; do
            [ -e "$f" ] || continue
            echo "  applied PR: $(sed -n '1s/^# //p' "$f")"
            echo "  if it was merged, undo it first with /update <name> unpr <number>"
        done
        # Roll back to the commit we started on and put the local changes
        # back, so the mod is exactly what was running before /update.
        # Everything local is still in the stash, so the clean is safe.
        g reset --hard -q "$before_full"
        g clean -fdq
        if ! g stash pop -q; then
            echo "rollback failed; local changes kept in: $(g stash list -n 1)"
            exit 7
        fi
        echo "rolled back to $before, local changes restored"
        exit 5
    fi
    echo "local changes restored"
fi

# Submodules the pull moved (gitlinks have mode 160000), including new ones.
# Only these are touched, so a submodule you moved by hand is left alone.
if [ "$before" != "$after" ]; then
    subs=$(g diff --raw --no-abbrev "$before_full" HEAD |
        awk '$1 == ":160000" || $2 == "160000" { sub(/^[^\t]*\t/, ""); print }')
    if [ -n "$subs" ]; then
        echo "updating submodules:"
        echo "$subs" | sed 's/^/  /'
        # Paths have no spaces in practice; word splitting is intended here.
        # shellcheck disable=SC2086
        if ! g submodule -q update --init --recursive -- $subs; then
            echo "git submodule update failed"
            exit 10
        fi
    fi
    echo "restart the server to load the changes"
fi

exit 0
