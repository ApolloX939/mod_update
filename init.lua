-- mod_update: /update <mod_name|game_id> runs `git stash / pull / stash pop`
-- on a mod, or on the game the server is running.
-- /update <name> pr <number|url> applies a pull request as local changes,
-- /update <name> unpr <number> undoes it, /update <name> prs lists them.
-- /update <name> branch lists branches, /update <name> branch <branch> switches.
-- /update install <url> [<folder>] git clones a new mod into the mods folder.
--
-- When files have the wrong owner, or after an install, the mod asks the host
-- to chown them to 1000:1000 and mark them safe for git (see host/).
--
-- Running git needs os.execute, which the mod sandbox removes. This mod must
-- be listed in secure.trusted_mods so it can get the insecure environment.

local modname = core.get_current_modname()
local modpath = core.get_modpath(modname)

local ie = core.request_insecure_environment()
if not ie then
    error("[" .. modname .. "] needs to be in secure.trusted_mods in minetest.conf")
end

-- Keep the insecure functions local; never hand `ie` to other code.
local os_execute = ie.os.execute
local os_tmpname = ie.os.tmpname
local os_remove = ie.os.remove
local os_rename = ie.os.rename
local io_open = ie.io.open

local UPDATE_SCRIPT = modpath .. "/update.sh"
local PR_SCRIPT = modpath .. "/pr.sh"
local BRANCH_SCRIPT = modpath .. "/branch.sh"
local INSTALL_SCRIPT = modpath .. "/install.sh"
local POLL_INTERVAL = 0.5 -- seconds
local TIMEOUT = 300       -- seconds before we stop waiting on git
local FIX_TIMEOUT = tonumber(core.settings:get("mod_update.fix_timeout")) or 60

-- Shared with the host's fixer (host/fix_ownership.sh).
local FIX_DIR = core.get_mod_data_path()
local FIX_REQUEST = FIX_DIR .. "/fix_request"
local FIX_RESPONSE = FIX_DIR .. "/fix_response"
core.mkdir(FIX_DIR)

local NOT_GIT, WRONG_OWNER, CLONED_WRONG_OWNER = 2, 9, 23

local RESULTS = {
    [0] = { level = "action", msg = "done" },
    [NOT_GIT] = { level = "error",  msg = "not a git repository" },
    [3] = { level = "error",  msg = "git stash failed, nothing changed" },
    [4] = { level = "error",  msg = "git pull failed, local changes restored" },
    [5] = { level = "error",  msg = "COLLISION between local changes and the update; rolled back to the previous version with local changes" },
    [6] = { level = "error",  msg = "git pull failed and local changes could not be restored; see git stash" },
    [7] = { level = "error",  msg = "COLLISION and the rollback failed; local changes kept in git stash" },
    [8] = { level = "error",  msg = "git is not installed in the server image" },
    [WRONG_OWNER] = { level = "error",  msg = "no write permission on the repo (wrong file owner)" },
    [10] = { level = "error", msg = "updated, but git submodule update failed; see the output" },
    [11] = { level = "error", msg = "could not fetch the PR" },
    [12] = { level = "error", msg = "the PR doesn't apply cleanly here, nothing changed" },
    [13] = { level = "error", msg = "that PR is already applied" },
    [14] = { level = "error", msg = "that PR isn't applied" },
    [15] = { level = "error", msg = "the PR can't be cleanly undone, nothing changed" },
    [16] = { level = "error", msg = "no git remote to fetch the PR from; pass its URL" },
    [17] = { level = "error", msg = "the PR has no changes to apply (already merged?)" },
    [18] = { level = "error", msg = "no such branch" },
    [19] = { level = "error", msg = "git checkout failed, nothing changed" },
    [20] = { level = "error", msg = "could not fetch the remotes, and that branch isn't known here" },
    [21] = { level = "error", msg = "that folder already exists" },
    [22] = { level = "error", msg = "git clone failed" },
    [CLONED_WRONG_OWNER] = { level = "error", msg = "cloned, but the files aren't owned by 1000:1000 and couldn't be changed" },
    [24] = { level = "error", msg = "the mods folder isn't writable by the server user" },
}

local USAGE = "Usage: /update <mod_name|game_id> [pr <number|url> | unpr <number> | prs | branch [<branch>]]"
    .. " or /update install <git url> [<folder>]"
    .. " or /update mods | enable|disable <mod|modpack> [<mod> ...|all]"

core.register_privilege("mod_update", {
    description = "Can update mods and the game from git with /update",
    give_to_singleplayer = false,
    give_to_admin = true,
})

-- Repos currently being updated (keyed by path), so the same repo isn't run
-- twice at once. Every mod inside the game shares the game's repo.
local running = {}

local game = core.get_game_info()

-- Find what to update: a loaded mod, or the running game by its id.
-- Returns the folder to run git in and the key used for the lock.
local function find_target(target)
    local path = core.get_modpath(target)
    if not path and target == game.id then
        path = game.path
    end
    if not path then
        return nil
    end
    local key = path
    if path:sub(1, #game.path + 1) == game.path .. "/" then
        key = game.path
    end
    return path, key
end

local function shell_quote(s)
    return "'" .. s:gsub("'", "'\\''") .. "'"
end

local function read_file(path)
    local f = io_open(path, "r")
    if not f then return nil end
    local data = f:read("*a")
    f:close()
    return data
end

local function tell(name, text)
    -- The player may have left while git ran.
    if core.get_player_by_name(name) then
        core.chat_send_player(name, text)
    end
end

local function report(job, code, output)
    running[job.key] = nil

    local result = RESULTS[code] or { level = "error", msg = "unexpected exit code " .. tostring(code) }
    output = (output or ""):gsub("%s+$", "")

    core.log(result.level, ("[%s] %s ran /update %s: %s\n%s")
        :format(modname, job.player, job.what, result.msg, output))

    local color = result.level == "error" and "#ff6060" or "#60ff60"
    tell(job.player, core.colorize(color, ("[update] %s: %s"):format(job.what, result.msg)))
    if output ~= "" then
        tell(job.player, output)
    end
end

-- Callbacks waiting on the request in flight, nil when there is none.
local fix_waiters = nil
local fix_count = 0

local function end_fix(ok, why)
    local waiters = fix_waiters
    fix_waiters = nil
    os_remove(FIX_REQUEST)
    for _, callback in ipairs(waiters) do
        callback(ok, why)
    end
end

local function poll_fix(id, waited)
    local answered, result = (read_file(FIX_RESPONSE) or ""):match("^(%S+) (%a+)")
    if answered == id then
        end_fix(result == "ok", "the host could not fix the ownership, check its journal")
    elseif waited >= FIX_TIMEOUT then
        end_fix(false, "no answer from the host fixer (is it installed? see the README)")
    else
        core.after(POLL_INTERVAL, poll_fix, id, waited + POLL_INTERVAL)
    end
end

-- Asks the host to chown mods and games to 1000:1000 and mark them safe for
-- git, then calls callback(ok, why_not). Requests made meanwhile share it.
local function request_fix(callback)
    if fix_waiters then
        fix_waiters[#fix_waiters + 1] = callback
        return
    end
    fix_count = fix_count + 1
    local id = ("%d-%d"):format(os.time(), fix_count)
    local f = io_open(FIX_REQUEST .. ".tmp", "w")
    if f then
        f:write(id, "\n")
        f:close()
    end
    if not f or not os_rename(FIX_REQUEST .. ".tmp", FIX_REQUEST) then
        callback(false, "could not write " .. FIX_REQUEST)
        return
    end
    fix_waiters = { callback }
    core.after(POLL_INTERVAL, poll_fix, id, 0)
end

local launch -- defined below; a fixed job is launched again

local function finish(job, code, output)
    os_remove(job.out)
    os_remove(job.status)
    output = (output or ""):gsub("%s+$", "")

    local wrong_owner = code == WRONG_OWNER or code == CLONED_WRONG_OWNER
    local installed = job.script == INSTALL_SCRIPT and (code == 0 or code == CLONED_WRONG_OWNER)
    if not (installed or (wrong_owner and not job.retried)) then
        return report(job, code, output)
    end

    if wrong_owner then
        tell(job.player, ("[update] %s: wrong file owner, asking the host to fix it..."):format(job.what))
    end
    request_fix(function(ok, why)
        if not ok then
            return report(job, code, output .. "\n" .. why)
        end
        local fixed = output .. "\nowned by 1000:1000 and marked safe for git"
        if installed then
            return report(job, 0, fixed)
        end
        job.retried = true
        if not launch(job) then
            report(job, code, fixed .. "\ncould not run it again")
        end
    end)
end

local function poll(job)
    local status = read_file(job.status)
    if status and status:match("%d+") then
        finish(job, tonumber(status:match("%d+")), read_file(job.out))
        return
    end
    job.waited = job.waited + POLL_INTERVAL
    if job.waited >= TIMEOUT then
        -- git may still be running; leave the lock so we don't start a second one on the same repo.
        core.log("error", ("[%s] /update %s timed out after %ds; output so far:\n%s")
            :format(modname, job.what, TIMEOUT, read_file(job.out) or ""))
        tell(job.player, core.colorize("#ff6060",
            ("[update] %s: timed out after %ds, check the server log"):format(job.what, TIMEOUT)))
        return
    end
    core.after(POLL_INTERVAL, poll, job)
end

-- Runs the job's script in the background. Returns false if it couldn't start.
function launch(job)
    job.out = os_tmpname()
    job.status = os_tmpname()
    job.waited = 0
    -- tmpname creates the status file; clear it so we only see the real exit code.
    os_remove(job.status)

    -- Run in the background so a slow pull doesn't freeze the server.
    local quoted = { shell_quote(job.script), shell_quote(job.path) }
    for _, a in ipairs(job.args) do
        quoted[#quoted + 1] = shell_quote(a)
    end
    local cmd = ("(sh %s > %s 2>&1; echo $? > %s.tmp && mv %s.tmp %s) &"):format(
        table.concat(quoted, " "),
        shell_quote(job.out),
        shell_quote(job.status), shell_quote(job.status), shell_quote(job.status))

    local ok = os_execute(cmd)
    if ok ~= 0 and ok ~= true then
        os_remove(job.out)
        return false
    end
    core.after(POLL_INTERVAL, poll, job)
    return true
end

-- Runs script (with the folder and args) in the background for a player.
-- Returns what the chat command returns.
local function start_job(name, what, key, script, path, args)
    local job = { what = what, key = key, player = name, script = script, path = path, args = args }
    if not launch(job) then
        return false, "Failed to start git (is git installed in the image?)"
    end

    running[key] = true
    core.log("action", ("[%s] %s started /update %s (%s)"):format(modname, name, what, path))
    return true, "[update] Running: " .. what .. "..."
end

-- /update mods, enable and disable: see mods.lua.
local manage_mods = assert(loadfile(modpath .. "/mods.lua"))({
    ie = ie, modname = modname, modpath = modpath, game = game, shell_quote = shell_quote,
})

-- Folder names a clone can go in; mod names are [a-z0-9_].
local function folder_of(url, given)
    local folder = given or url:match("([^/:]+)/*$") or ""
    return (folder:gsub("%.git$", ""))
end

-- /update install <url> [<folder>]: git clones a mod into the mods folder.
local function install(name, url, given, count)
    if not url or count > 3 then
        return false, "Usage: /update install <git url> [<folder>]"
    end
    -- https:// or ssh (git@host:owner/repo). Not file paths, and not git's
    -- command-running transports.
    local ok_url = url:match("^https://[%w%.%-]+/[%w%._%-/~]+$")
        or url:match("^git@[%w%.%-]+:[%w%._%-/~]+$")
        or url:match("^ssh://git@[%w%.%-]+/[%w%._%-/~]+$")
    if not ok_url or url:find("..", 1, true) then
        return false, "Expected an https:// or git@host:owner/repo url, got: " .. url
    end
    local folder = folder_of(url, given)
    if not folder:match("^[%w_]+$") then
        return false, "Can't make a mod folder name from that (use letters, digits and _): "
            .. (folder ~= "" and folder or "?")
    end
    local mods = modpath:match("^(.*)/[^/]+$")
    if not mods then
        return false, "Can't find the mods folder"
    end
    local key = mods .. "/" .. folder
    if running[key] then
        return false, "Already installing that"
    end
    -- install.sh <mods_dir> <folder> <url>: start_job passes the folder first.
    return start_job(name, "install " .. folder, key, INSTALL_SCRIPT, mods, { folder, url })
end

core.register_chatcommand("update", {
    params = "<mod_name|game_id> [pr <number|url> | unpr <number> | prs | branch [<branch>]]"
        .. " | install <git url> [<folder>] | mods | enable|disable <mod|modpack> [<mod> ...|all]",
    description = "Install a mod from a git url, or update a mod or the game from git (stash local changes, pull, pop them back),"
        .. " apply/undo/list pull requests applied as local changes, list/switch branches,"
        .. " or list, enable and disable mods in world.mt",
    privs = { mod_update = true },
    func = function(name, param)
        local words = {}
        for w in param:gmatch("%S+") do
            words[#words + 1] = w
        end
        local mod, action, arg = words[1], words[2], words[3]
        if mod == "mods" or mod == "enable" or mod == "disable" then
            return manage_mods(name, words)
        end
        if mod == "install" then
            return install(name, words[2], words[3], #words)
        end
        if not mod or #words > 3 then
            return false, USAGE .. " (this game is '" .. game.id .. "')"
        end
        if not mod:match("^[%w_]+$") then
            return false, "Invalid name: " .. mod
        end

        -- Which script to run, its arguments after the folder, and a label.
        local script, args, what
        if not action then
            script, args, what = UPDATE_SCRIPT, {}, mod
        elseif action == "pr" and arg then
            local number = arg:match("^#?(%d+)$")
            local url
            if not number then
                -- e.g. https://codeberg.org/owner/repo/pulls/192 or
                -- https://github.com/owner/repo/pull/192
                url, number = arg:match("^(https://[%w%.%-]+/[%w%._%-]+/[%w%._%-]+)/pulls?/(%d+)")
            end
            if not number then
                return false, "Expected a PR number or URL, got: " .. arg
            end
            script, args, what = PR_SCRIPT, { "apply", number, url }, mod .. " PR #" .. number
        elseif action == "unpr" and arg and arg:match("^#?%d+$") then
            local number = arg:match("%d+")
            script, args, what = PR_SCRIPT, { "revert", number }, mod .. " undo PR #" .. number
        elseif action == "prs" and not arg then
            script, args, what = PR_SCRIPT, { "list" }, mod .. " PRs"
        elseif action == "branch" then
            if arg and not (arg:match("^[%w_./%-]+$") and arg:sub(1, 1) ~= "-") then
                return false, "Invalid branch name: " .. arg
            end
            script, args, what = BRANCH_SCRIPT, { arg }, arg and (mod .. " branch " .. arg)
                or (mod .. " branches")
        else
            return false, USAGE
        end

        -- Only loaded mods and the running game can be found this way.
        local path, key = find_target(mod)
        if not path then
            return false, "'" .. mod .. "' is not a loaded mod or the game ('" .. game.id .. "') on this server"
        end
        if running[key] then
            return false, "Another /update on that repo is already running"
        end

        return start_job(name, what, key, script, path, args)
    end,
})
