# A working-tree file owned by someone else must be caught before git touches
# anything, not only files in .git.
. "$(dirname "$0")/lib.sh"

chmod 755 "$tmp"
make_clone
chown -R 1000:1000 "$tmp/c"
chown 0:0 "$tmp/c/f"
setpriv --reuid=1000 --regid=1000 --clear-groups env HOME=/tmp sh "$src/update.sh" "$tmp/c" > "$tmp/out" 2>&1
check "reports wrong ownership" 9 $?

exit $failed
