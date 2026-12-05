# The host fixer, run as root: chowns mods and games to 1000:1000, marks them
# safe for git, and answers the mod's request without writing anything as root
# into folders the server user controls.
. "$(dirname "$0")/lib.sh"

chmod 755 "$tmp"
# Like /root on a real host: the server user can't walk down to the data folder.
mkdir -m 700 "$tmp/private"
data=$tmp/private/data
box=$data/mod_data/mod_update
mkdir -p "$data/mods/a/.git" "$data/games/g" "$box"
touch "$data/mods/a/.git/index" "$data/games/g/f" "$tmp/secret" "$tmp/victim"
ln -s "$tmp/secret" "$data/mods/a/escape"
chown -R 1000:1000 "$data/mod_data"
echo 'abc-1; rm -rf /' > "$box/fix_request"
# A planted link where the answer goes must be replaced, not written through.
ln -s "$tmp/victim" "$box/fix_response"
chown -h 1000:1000 "$box/fix_request" "$box/fix_response"

sh "$src/host/fix_ownership.sh" "$data" > "$tmp/out" 2>&1
check "succeeds" 0 $?
check "nothing left owned by others" "" "$(find "$data/mods" "$data/games" ! -user 1000 -o ! -group 1000)"
check "symlink targets are not chowned" 0 "$(stat -c %u "$tmp/secret")"
check "marked safe for git" "$data/mods/a $data/games/g" \
    "$(git config --global --get-all safe.directory | tr '\n' ' ' | sed 's/ $//')"
check "request consumed" no "$([ -e "$box/fix_request" ] && echo yes || echo no)"
check "answer carries the cleaned id" "abc-1rm-rf ok" "$(cat "$box/fix_response")"
check "answer is a plain file owned by the server user" "1000 regular file" "$(stat -c '%u %F' "$box/fix_response")"
check "planted link target untouched" "" "$(cat "$tmp/victim")"

# A request folder swapped for a link elsewhere is not followed.
mkdir "$tmp/other"
touch "$tmp/other/fix_request"
chown -R 1000:1000 "$tmp/other"
rm -rf "$box"
ln -s "$tmp/other" "$box"
sh "$src/host/fix_ownership.sh" "$data" > "$tmp/out" 2>&1
check "linked request folder: fails" 1 $?
check "linked request folder: its files left alone" yes     "$([ -e "$tmp/other/fix_request" ] && [ ! -e "$tmp/other/fix_response" ] && echo yes || echo no)"

exit $failed
