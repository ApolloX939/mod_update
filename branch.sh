#!/bin/sh
# Usage: branch.sh <dir>             lists the current branch and the others
#        branch.sh <dir> <branch>    switches to <branch> and pulls it
#
# Like update.sh: local changes (including untracked files) are stashed
# before switching and popped back on the new branch. A branch that only
# exists on a remote is created to track it (git's usual checkout shortcut).
#
# Exit codes (read by init.lua), on top of common.sh's 2, 8, 9:
#   0  done, local changes (if any) restored
#   3  stash failed (nothing was changed)
#   4  pull failed (back on the original branch, local changes restored)
#   5  popping local changes collided; back on the original branch and
#      commit with local changes restored
#   6  switching or pulling failed AND restoring the stash failed
#   7  collision AND the rollback failed; local changes kept in the stash
#  10  switched, but updating submodules failed
#  18  no such branch (locally or on a remote)
#  19  git checkout failed (nothing was changed)
#  20  fetching failed, and the branch isn't known locally

dir=$1
want=$2

. "$(dirname "$0")/common.sh"

if [ -z "$want" ]; then
    g fetch -q --all --prune 2>&1 || echo "(could not fetch the remotes; showing what is known)"
    current=$(g symbolic-ref -q --short HEAD || echo "(detached at $(g rev-parse --short HEAD))")
    echo "current: $current"
    echo "local:"
    g for-each-ref --format='  %(refname:short)' refs/heads
    echo "remote:"
    g for-each-ref --format='  %(refname:short)' refs/remotes | grep -v '/HEAD$'
    exit 0
fi

if ! g check-ref-format --branch "$want" >/dev/null 2>&1; then
    echo "invalid branch name: $want"
    exit 18
fi

fetched=1
g fetch -q --all --prune || fetched=0

# Known locally, or on exactly the remotes git can pick from.
if ! g show-ref --verify -q "refs/heads/$want" &&
    [ -z "$(g for-each-ref --format='x' "refs/remotes/*/$want")" ]; then
    if [ "$fetched" = 0 ]; then
        echo "could not fetch, and no branch '$want' is known here"
        exit 20
    fi
    echo "no branch '$want' here or on the remotes (try: /update <name> branch)"
    exit 18
fi

before_full=$(g rev-parse HEAD)
before_branch=$(g symbolic-ref -q --short HEAD)
before=$(g rev-parse --short HEAD)
stashed=0

# Stash even when already on the branch: a failed pull ends in go_back, which
# resets and cleans the tree.
if [ -n "$(g status --porcelain)" ]; then
    echo "local changes found, stashing"
    g stash push -q --include-untracked -m "mod_update $(date -u +%Y-%m-%dT%H:%M:%SZ)" || {
        echo "git stash failed"
        exit 3
    }
    stashed=1
fi

if [ "$before_branch" = "$want" ]; then
    echo "already on $want"
else
    if ! g checkout -q "$want" 2>&1; then
        echo "git checkout $want failed"
        if [ "$stashed" = 1 ]; then
            if ! g stash pop -q; then
                echo "restoring local changes failed; they are still in: $(g stash list -n 1)"
                exit 6
            fi
            echo "local changes restored"
        fi
        exit 19
    fi
    echo "switched to $want"
fi

# Back to where we started (used when a later step fails). Local changes
# must already be out of the tree, i.e. in the stash.
go_back() {
    g reset --hard -q
    g clean -fdq
    if [ -n "$before_branch" ]; then
        g checkout -q "$before_branch" && g reset --hard -q "$before_full"
    else
        g checkout -q --detach "$before_full"
    fi
}

if g rev-parse -q --verify '@{u}' >/dev/null 2>&1; then
    if ! g pull -q --ff-only; then
        echo "git pull failed"
        go_back
        if [ "$stashed" = 1 ]; then
            if ! g stash pop -q; then
                echo "restoring local changes failed; they are still in: $(g stash list -n 1)"
                exit 6
            fi
            echo "local changes restored"
        fi
        echo "back on ${before_branch:-$before}"
        exit 4
    fi
else
    echo "$want has no upstream branch, so nothing to pull"
fi

after=$(g rev-parse --short HEAD)
echo "now at $want ($after)"

if [ "$stashed" = 1 ]; then
    if ! g stash pop -q; then
        echo "COLLISION: local changes conflict with branch $want"
        g diff --name-only --diff-filter=U | sed 's/^/  conflict: /'
        # Everything local is still in the stash, so resetting is safe.
        go_back
        if ! g stash pop -q; then
            echo "rollback failed; local changes kept in: $(g stash list -n 1)"
            exit 7
        fi
        echo "rolled back to ${before_branch:-$before}, local changes restored"
        exit 5
    fi
    echo "local changes restored"
fi

# Submodules that differ between the two commits (gitlinks have mode 160000).
if [ "$before_full" != "$(g rev-parse HEAD)" ]; then
    subs=$(g diff --raw --no-abbrev "$before_full" HEAD |
        awk '$1 == ":160000" || $2 == "160000" { sub(/^[^\t]*\t/, ""); print }')
    if [ -n "$subs" ]; then
        echo "updating submodules:"
        echo "$subs" | sed 's/^/  /'
        # shellcheck disable=SC2086
        if ! g submodule -q update --init --recursive -- $subs; then
            echo "git submodule update failed"
            exit 10
        fi
    fi
    echo "restart the server to load the changes"
fi

exit 0
