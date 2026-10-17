#!/bin/sh
# Usage: pr.sh <dir> apply <number> [repo_url]
#        pr.sh <dir> revert <number>
#        pr.sh <dir> list
#
# Applies a pull request's changes as uncommitted local changes, like a
# hand-applied .patch file, so /update keeps them across pulls (stash/pop).
# The patch is saved in .git/mod_update/ so the PR can be reverted later.
#
# Without repo_url the PR is fetched from the "upstream" remote, or "origin"
# if there is none. Works with Codeberg/Forgejo/Gitea and GitHub, which all
# publish PRs as refs/pull/<n>/head.
#
# Exit codes (read by init.lua), on top of common.sh's 2, 8, 9:
#   0  done
#  11  fetching the PR failed
#  12  the PR doesn't apply cleanly here (nothing was changed)
#  13  that PR is already applied
#  14  that PR isn't applied
#  15  the PR can't be cleanly undone (files were changed since)
#  16  no remote to fetch from
#  17  the PR has no changes to apply (already merged?)

dir=$1
action=$2
n=$3
url=$4

. "$(dirname "$0")/common.sh"

patch=$store/pr-$n.patch

# First line of a saved patch, without the leading "# ".
describe() {
    sed -n '1s/^# //p' "$1"
}

list() {
    found=0
    for f in "$store"/pr-*.patch; do
        [ -e "$f" ] || continue
        found=1
        echo "  $(describe "$f")"
    done
    [ "$found" = 1 ] || echo "  no PRs applied"
}

drop_refs() {
    g update-ref -d refs/mod_update/base 2>/dev/null
    g update-ref -d refs/mod_update/pr 2>/dev/null
    rm -f "$patch.tmp"
}

case $action in
list)
    echo "applied PRs:"
    list
    exit 0
    ;;

apply)
    if [ -e "$patch" ]; then
        echo "already applied: $(describe "$patch")"
        exit 13
    fi
    if [ -z "$url" ]; then
        remote=upstream
        g remote get-url upstream >/dev/null 2>&1 || remote=origin
        url=$(g remote get-url "$remote" 2>/dev/null) || {
            echo "no 'upstream' or 'origin' remote; pass the PR's URL instead"
            exit 16
        }
        echo "using remote '$remote'"
    fi

    echo "fetching PR #$n from $url"
    # HEAD is the repo's default branch, which the PR is (almost always)
    # based on. Diffing from where they meet gives just the PR's changes.
    if ! g fetch -q --no-tags "$url" \
        "+HEAD:refs/mod_update/base" "+refs/pull/$n/head:refs/mod_update/pr"; then
        echo "git fetch failed (does PR #$n exist there?)"
        drop_refs
        exit 11
    fi
    sha=$(g rev-parse --short refs/mod_update/pr)
    base=$(g merge-base refs/mod_update/base refs/mod_update/pr)

    if g diff --quiet "$base" refs/mod_update/pr; then
        echo "PR #$n ($sha) has no changes compared to the default branch (already merged?)"
        drop_refs
        exit 17
    fi

    mkdir -p "$store"
    # git apply skips the leading comment line.
    {
        echo "# PR #$n from $url at $sha, applied $(date -u +%Y-%m-%dT%H:%M:%SZ)"
        g diff --no-ext-diff --no-color --binary "$base" refs/mod_update/pr
    } > "$patch.tmp"

    # git apply is all-or-nothing, so a failed check leaves the tree as it was.
    if ! g apply --check "$patch.tmp"; then
        echo "PR #$n doesn't apply cleanly here; nothing was changed"
        drop_refs
        exit 12
    fi
    g apply "$patch.tmp"
    mv "$patch.tmp" "$patch"
    drop_refs
    echo "applied PR #$n ($sha):"
    g apply --stat "$patch" | tail -n 1
    echo "restart the server to load the changes"
    exit 0
    ;;

revert)
    if [ ! -e "$patch" ]; then
        echo "PR #$n isn't applied here. Applied PRs:"
        list
        exit 14
    fi
    if ! g apply -R --check "$patch"; then
        echo "can't cleanly undo PR #$n: files it touched were changed since"
        exit 15
    fi
    g apply -R "$patch"
    rm -f "$patch"
    echo "reverted PR #$n"
    echo "restart the server to load the changes"
    exit 0
    ;;
esac

echo "unknown action: $action"
exit 1
