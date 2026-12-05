# A failed pull on the branch that is already checked out must keep local changes.
. "$(dirname "$0")/lib.sh"

make_clone
(cd "$tmp/up" && echo two > f && git commit -qam 2)
echo LOCAL > "$tmp/c/f"
echo NEW > "$tmp/c/untracked"
sh "$src/branch.sh" "$tmp/c" main > "$tmp/out" 2>&1
check "conflicting edit: succeeds or reports a collision" 5 $?
check "conflicting edit: local edit kept" LOCAL "$(cat "$tmp/c/f")"
check "conflicting edit: untracked file kept" NEW "$(cat "$tmp/c/untracked" 2>/dev/null)"

mv "$tmp/up" "$tmp/up.gone"
sh "$src/branch.sh" "$tmp/c" main > "$tmp/out" 2>&1
check "unreachable remote: pull failure" 4 $?
check "unreachable remote: local edit kept" LOCAL "$(cat "$tmp/c/f")"
check "unreachable remote: untracked file kept" NEW "$(cat "$tmp/c/untracked" 2>/dev/null)"
check "unreachable remote: nothing left in the stash" 0 "$(git -C "$tmp/c" stash list | wc -l)"

exit $failed
