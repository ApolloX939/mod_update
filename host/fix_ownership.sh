#!/bin/sh
# Usage: fix_ownership.sh <data_dir>      (on the host, as root)
# Gives <data_dir>/mods and <data_dir>/games to 1000:1000, the user the
# server's containers run as, and marks them safe for git with the
# safe_dirs.sh next to this script. Started by a systemd path unit when the
# mod writes <data_dir>/mod_data/mod_update/fix_request.
#
# Keep this script outside the data folder: the server user must not be able
# to change what root runs.

OWNER=1000:1000
data=$(cd "${1:?usage: fix_ownership.sh <data_dir>}" && pwd -P) || exit 1
here=$(cd "$(dirname "$0")" && pwd)
box=$data/mod_data/mod_update

# The server user usually can't walk down to the data folder (/root is
# private), so root steps into $box and that user works there by relative name.
# The folder must really be there, not a link to somewhere else.
if ! cd -P "$box" || [ "$(pwd -P)" != "$box" ]; then
    echo "fix_ownership: $box is missing or is a link"
    exit 1
fi

# The server user controls everything in $box, so only that user touches it:
# nothing planted there can make root read or write somewhere else.
as_server() {
    setpriv --reuid="${OWNER%%:*}" --regid="${OWNER##*:}" --clear-groups "$@"
}

# The request only names itself, so the mod can tell which answer is its own.
id=$(as_server timeout 5 head -c 64 fix_request 2>/dev/null | tr -cd 'A-Za-z0-9-')
# Removed first, so a request made while we work starts us again.
as_server rm -rf fix_request

result=ok
for sub in mods games; do
    dir=$data/$sub
    [ -d "$dir" ] && [ ! -L "$dir" ] || continue
    # -P: never follow links out of the folder.
    chown -R -P "$OWNER" "$dir" || result=failed
done
bash "$here/safe_dirs.sh" "$data" || result=failed

# mv replaces whatever is at the destination, links included.
as_server sh -c 'printf "%s %s\n" "$1" "$2" > "$3.new.$$" && mv -fT "$3.new.$$" "$3"' \
    sh "$id" "$result" fix_response || result=failed

echo "fix_ownership $data: $result"
[ "$result" = ok ]
