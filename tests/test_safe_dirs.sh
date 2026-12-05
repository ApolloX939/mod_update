# safe_dirs.sh must mark the folders of the base it was given, once each.
. "$(dirname "$0")/lib.sh"

mkdir -p "$tmp/data/mods/a" "$tmp/data/games/g" "$tmp/elsewhere"
ln -s "$tmp/elsewhere" "$tmp/data/mods/link"
bash "$src/host/safe_dirs.sh" "$tmp/data/"
bash "$src/host/safe_dirs.sh" "$tmp/data"
check "marks the given base's folders once, skipping symlinks" \
    "$tmp/data/mods/a $tmp/data/games/g" \
    "$(git config --global --get-all safe.directory | tr '\n' ' ' | sed 's/ $//')"

exit $failed
