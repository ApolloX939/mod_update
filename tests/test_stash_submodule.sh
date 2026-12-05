# When the only change is inside a submodule, git stashes nothing. An older,
# unrelated stash must not be popped in its place.
. "$(dirname "$0")/lib.sh"

make_clone
git init -q -b main "$tmp/sub"
(cd "$tmp/sub" && echo s > s && git add s && git commit -qm s)
(cd "$tmp/up" &&
    git -c protocol.file.allow=always submodule -q add "$tmp/sub" sm &&
    git commit -qm sm && git branch other)
git -C "$tmp/c" pull -q
git -C "$tmp/c" -c protocol.file.allow=always submodule -q update --init
(cd "$tmp/c" && echo OLD > f && git stash -q && echo dirt >> sm/s)

sh "$src/update.sh" "$tmp/c" > "$tmp/out" 2>&1
check "update: succeeds" 0 $?
check "update: old stash not applied" one "$(cat "$tmp/c/f")"
check "update: old stash still there" 1 "$(git -C "$tmp/c" stash list | wc -l)"

sh "$src/branch.sh" "$tmp/c" other > "$tmp/out" 2>&1
check "branch: succeeds" 0 $?
check "branch: old stash not applied" one "$(cat "$tmp/c/f")"
check "branch: old stash still there" 1 "$(git -C "$tmp/c" stash list | wc -l)"

exit $failed
