# Runs the real init.lua in a headless Luanti server, with the git scripts
# stubbed out and a fake host fixer answering requests.
. /src/tests/lib.sh
src=/src

# scenario <command> <exit codes of the stubbed script> <fixer: ok|failed|none>
scenario() {
    w=$tmp/s
    rm -rf "$w"
    mkdir -p "$w/home" "$w/games/testgame" "$w/world/worldmods/mod_update"
    mod=$w/world/worldmods/mod_update
    cp "$src/init.lua" "$src/mod.conf" "$mod/"
    cp -r "$src/tests/mod/harness" "$w/world/worldmods/"
    echo "$2" | tr ' ' '\n' > "$w/codes"
    : > "$w/calls"
    : > "$w/requests"
    for s in update.sh install.sh; do
        cat > "$mod/$s" <<STUB
echo call >> $w/calls
code=\$(sed -n "\$(wc -l < $w/calls)p" $w/codes)
echo "stub output"
exit \${code:-0}
STUB
    done
    echo "title = Test" > "$w/games/testgame/game.conf"
    printf 'gameid = testgame\nbackend = sqlite3\nload_mod_mod_update = true\nload_mod_harness = true\n' \
        > "$w/world/world.mt"
    printf 'secure.enable_security = true\nsecure.trusted_mods = mod_update\nmod_update.fix_timeout = 3\ntest_command = %s\nport = 30999\nserver_announce = false\n' \
        "$1" > "$w/minetest.conf"

    fixer_pid=
    if [ "$3" != none ]; then
        (while :; do
            for r in $(find "$w" -name fix_request); do
                id=$(cat "$r"); rm "$r"; echo "$id" >> "$w/requests"
                echo "$id $3" > "$(dirname "$r")/fix_response"
            done
            sleep 0.2
        done) &
        fixer_pid=$!
    fi
    HOME=$w/home MINETEST_GAME_PATH=$w/games timeout 40 luantiserver \
        --world "$w/world" --config "$w/minetest.conf" --gameid testgame > "$w/log" 2>&1
    [ -n "$fixer_pid" ] && kill "$fixer_pid"
    calls=$(wc -l < "$w/calls")
    requests=$(wc -l < "$w/requests")
}

logged() { grep -qF -- "$1" "$w/log" && echo yes || echo no; }

show_on_failure() { [ "$failed" = 1 ] && [ -z "$shown" ] && tail -n 20 "$w/log" && shown=1; }

scenario mod_update "9 0" ok
check "wrong owner: asks the host to fix it" 1 "$requests"
check "wrong owner: retries after the fix" 2 "$calls"
check "wrong owner: ends done" yes "$(logged '/update mod_update: done')"
show_on_failure

scenario mod_update "9 9" ok
check "still wrong: only one retry" 2 "$calls"
check "still wrong: one request" 1 "$requests"
check "still wrong: reports the error" yes "$(logged 'wrong file owner')"
show_on_failure

scenario mod_update "9" failed
check "fix fails: no retry" 1 "$calls"
check "fix fails: says so" yes "$(logged 'the host could not fix the ownership')"
show_on_failure

scenario mod_update "9" none
check "no fixer: no retry" 1 "$calls"
check "no fixer: says so" yes "$(logged 'no answer from the host fixer')"
check "no fixer: request withdrawn" 0 "$(find "$w" -name fix_request | wc -l)"
show_on_failure

scenario "install https://example.com/o/newmod" "0" ok
check "install: asks the host to mark it safe" 1 "$requests"
check "install: reports it" yes "$(logged 'owned by 1000:1000 and marked safe for git')"
show_on_failure

scenario "install https://example.com/o/newmod" "23" ok
check "install, wrong owner: fixed by the host" yes "$(logged '/update install newmod: done')"
check "install, wrong owner: not cloned again" 1 "$calls"
show_on_failure

scenario mod_update "4" ok
check "other errors: no request" 0 "$requests"
show_on_failure

exit $failed
