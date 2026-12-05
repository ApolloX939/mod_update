# /update mods, enable and disable against a real world.mt in headless Luanti.
. /src/tests/lib.sh
src=/src
w=$tmp/w
mods=$w/home/.minetest/mods

mod() { # mod <dir below mods> <name> [<depends>] [<code>]
    mkdir -p "$mods/$1"
    printf 'name = %s\ndepends = %s\n' "$2" "$3" > "$mods/$1/mod.conf"
    echo "$4" > "$mods/$1/init.lua"
}
pack() {
    mkdir -p "$mods/$1"
    echo "name = $1" > "$mods/$1/modpack.conf"
}

reset_world() {
    rm -rf "$w"
    mkdir -p "$mods/mod_update" "$w/games/testgame/mods/gamemod" "$w/world"
    cp "$src"/*.lua "$src/mod.conf" "$mods/mod_update/"
    cp -r "$src/tests/mod/harness" "$mods/"
    echo "title = Test" > "$w/games/testgame/game.conf"
    echo "name = gamemod" > "$w/games/testgame/mods/gamemod/mod.conf"
    : > "$w/games/testgame/mods/gamemod/init.lua"
    mod library library gamemod
    mod app-folder app "library, gamemod"
    mod broken broken "nowhere"
    mod secret secret "" "core.request_insecure_environment()"
    pack money
    mod money/um_core um_core
    mod money/um_plain um_plain um_core
    mod money/um_dummy um_dummy um_core
    mod money/um_dump um_dump um_core
    printf 'gameid = testgame\nbackend = sqlite3\n# keep me\npgsql_connection = password=hunter2\nload_mod_mod_update = true\nload_mod_harness = true\nload_mod_app = false\n' \
        > "$w/world/world.mt"
}

# server [<command>]: one server run, running the command if given.
server() {
    printf 'secure.enable_security = true\nsecure.trusted_mods = mod_update\ntest_wait = 0.5\nport = 30998\nserver_announce = false\n%s\n' \
        "${1:+test_command = $1}" > "$w/minetest.conf"
    HOME=$w/home MINETEST_GAME_PATH=$w/games timeout 40 luantiserver \
        --world "$w/world" --config "$w/minetest.conf" --gameid testgame > "$w/log" 2>&1
}
logged() { grep -qF -- "$1" "$w/log" && echo yes || echo no; }
setting() { sed -n "s/^load_mod_$1 *= *//p" "$w/world/world.mt"; }
show_on_failure() { [ "$failed" = 1 ] && [ -z "$shown" ] && cat "$w/log" && shown=1; }

reset_world
server "enable app"
check "enable: the mod" true "$(setting app)"
check "enable: its dependency too" true "$(setting library)"
check "enable: says what was turned on" yes "$(logged 'enabled: app, library')"
check "enable: other lines kept" "# keep me|pgsql_connection = password=hunter2" \
    "$(grep -e '^#' -e '^pgsql' "$w/world/world.mt" | tr '\n' '|' | sed 's/|$//')"
check "enable: world.mt not printed" no "$(logged hunter2)"
check "enable: backup made" yes "$([ -f "$w/world/world.mt.bak-mod_update" ] && echo yes || echo no)"
show_on_failure
server
check "enable: both load after a restart" "yes yes" "$(logged 'loaded app;') $(logged 'loaded library;')"

reset_world
server "enable app-folder"
check "enable by folder name" true "$(setting app)"

reset_world
server "enable broken"
check "missing dependency: refused" yes "$(logged 'nowhere')"
check "missing dependency: nothing changed" "" "$(setting broken)"

reset_world
server "enable secret"
check "needs trust: warns" yes "$(logged 'add secret to secure.trusted_mods')"

reset_world
server "enable money"
check "modpack: only lists" "" "$(setting um_core)$(setting um_plain)$(setting um_dummy)"
check "modpack: lists its mods" "yes yes" "$(logged 'um_dummy') $(logged 'um_dump')"
show_on_failure

reset_world
server "enable money um_plain"
check "modpack choice: chosen and its dependency" "true true" "$(setting um_plain) $(setting um_core)"
check "modpack choice: others left alone" "" "$(setting um_dummy)$(setting um_dump)"

reset_world
server "enable money all"
check "modpack all" "true true true true" \
    "$(setting um_core) $(setting um_plain) $(setting um_dummy) $(setting um_dump)"

reset_world
server "enable money library"
check "modpack choice outside the pack: refused" "" "$(setting library)"

reset_world
server "enable gamemod"
check "game mod: nothing written" "" "$(setting gamemod)"
check "game mod: explains" yes "$(logged 'part of the game')"

reset_world
server "mods"
check "mods: shows state" "yes yes" "$(logged '[on]  mod_update') $(logged '[off] app')"
show_on_failure

reset_world
server "enable money um_plain"
server "disable um_core"
check "disable needed mod: refused" true "$(setting um_core)"
check "disable needed mod: names who needs it" yes "$(logged 'um_plain needs um_core')"

server "disable um_plain"
check "disable: set to false" false "$(setting um_plain)"
check "disable: dependency stays on" true "$(setting um_core)"
check "disable: other lines kept" "# keep me" "$(grep '^#' "$w/world/world.mt")"
show_on_failure

server "enable money um_plain"
server "disable money um_core um_plain"
check "disable several of a modpack" "false false" "$(setting um_core) $(setting um_plain)"

server "enable money all"
server "disable money"
check "disable modpack: all off" "false false false false" \
    "$(setting um_core) $(setting um_plain) $(setting um_dummy) $(setting um_dump)"
check "disable modpack: never-listed mods not added" "" "$(setting secret)"

server "disable mod_update"
check "disable mod_update: refused" true "$(setting mod_update)"

server "disable app"
check "disable what is off: nothing to do" yes "$(logged 'already disabled')"
server
check "server still starts after disabling" yes "$(logged 'loaded mod_update;')"

reset_world
echo "load_mod_um_core = mods/money/um_core" >> "$w/world/world.mt"
server "disable um_core"
check "disable a mod enabled by path" false "$(setting um_core)"

exit $failed
