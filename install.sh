#!/bin/sh
# Usage: install.sh <mods_dir> <folder_name> <repo_url>
# Clones a repo into <mods_dir>/<folder_name> and makes sure the files belong
# to 1000:1000, the user the server's containers run as.
#
# Exit codes (read by init.lua), plus 8 (no git):
#   0  installed
#  21  that folder already exists
#  22  git clone failed (nothing was left behind)
#  23  the files couldn't be given to 1000:1000
#  24  the mods folder isn't writable by the server user

mods=$1
folder=$2
url=$3
OWNER=1000:1000
target=$mods/$folder

if ! command -v git >/dev/null 2>&1; then
    echo "git is not installed in the server image (rebuild it: docker compose build luanti)"
    exit 8
fi
if [ -e "$target" ]; then
    echo "$target already exists"
    exit 21
fi
if [ ! -w "$mods" ]; then
    echo "$mods isn't writable by the server user ($(id -u):$(id -g))"
    exit 24
fi

# The ext:: and file transports run commands or read local paths: never.
if ! git -c safe.directory='*' -c protocol.ext.allow=never -c protocol.file.allow=never \
    clone -q --recurse-submodules -- "$url" "$target" 2>&1; then
    echo "git clone failed"
    rm -rf "$target"
    exit 22
fi
echo "cloned $url into $target"

if [ -f "$target/mod.conf" ] || [ -f "$target/init.lua" ]; then
    echo "to use it: enable load_mod_$folder = true in the world's world.mt, then restart the server"
elif [ -f "$target/modpack.conf" ] || [ -f "$target/modpack.txt" ]; then
    echo "a modpack: enable each of its mods in world.mt, then restart the server"
else
    echo "warning: no mod.conf or init.lua in it; is it a mod?"
fi

# Root can chown; the server user already owns what it cloned. Either way,
# end up with everything owned by 1000:1000.
chown -R "$OWNER" "$target" 2>/dev/null
bad=$(find "$target" ! -user "${OWNER%%:*}" 2>/dev/null | head -n 3)
if [ -n "$bad" ]; then
    echo "not owned by $OWNER (the server runs as $(id -u):$(id -g)), e.g.:"
    echo "$bad" | sed 's/^/  /'
    echo "fix on the host: sudo chown -R $OWNER <host folder of $target>"
    exit 23
fi
echo "owned by $OWNER"

exit 0
