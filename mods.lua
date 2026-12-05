-- /update mods, enable and disable: which installed mods the world loads, kept
-- in the load_mod_ lines of world.mt.
--
-- world.mt also holds database passwords: never log or send its contents.

local env = ...
local io_open, io_popen, os_rename = env.ie.io.open, env.ie.io.popen, env.ie.os.rename
local shell_quote = env.shell_quote

local MODS_DIR = env.modpath:match("^(.*)/[^/]+$")
local WORLD_MT = core.get_worldpath() .. "/world.mt"
local BACKUP = WORLD_MT .. ".bak-mod_update"

local function read_file(path)
    local f = io_open(path, "r")
    if not f then return nil end
    local data = f:read("*a")
    f:close()
    return data
end

local function write_file(path, data)
    local f = io_open(path, "w")
    if not f then return false end
    local ok = f:write(data)
    return f:close() and ok and true or false
end

local function split_list(s)
    local list = {}
    for item in (s or ""):gmatch("[^,%s]+") do
        list[#list + 1] = item
    end
    return list
end

local function conf_value(text, key)
    return ("\n" .. (text or "") .. "\n")
        :match("\n[ \t]*" .. key .. "[ \t]*=[ \t]*([^\r\n]-)[ \t]*\r?\n")
end

local function hard_depends(dir, conf)
    if conf then
        return split_list(conf_value(conf, "depends"))
    end
    -- Old mods: one per line, optional ones end in "?".
    local list = {}
    for line in (read_file(dir .. "/depends.txt") or ""):gmatch("[^\r\n]+") do
        local name = line:match("^%s*([%w_]+)%s*$")
        if name then list[#list + 1] = name end
    end
    return list
end

-- Every mod and modpack below root, laid out the way Luanti reads them: mods
-- sit in root or in (nested) modpacks.
local function scan(root)
    local mods, packs = {}, {}
    local pipe = io_popen("find -L " .. shell_quote(root) .. " -mindepth 2 -maxdepth 6"
        .. " \\( -name init.lua -o -name modpack.conf -o -name modpack.txt \\) 2>/dev/null")
    if not pipe then return mods, packs end
    local is_pack, has_init, dirs = {}, {}, {}
    for path in pipe:lines() do
        local dir, file = path:match("^(.*)/([^/]+)$")
        if not is_pack[dir] and not has_init[dir] then
            dirs[#dirs + 1] = dir
        end
        if file == "init.lua" then has_init[dir] = true else is_pack[dir] = true end
    end
    pipe:close()
    table.sort(dirs) -- parents come before their children

    local pack_at = {}
    for _, dir in ipairs(dirs) do
        local parent, folder = dir:match("^(.*)/([^/]+)$")
        -- Folders inside a mod, or hidden ones, are not mods.
        if folder:sub(1, 1) ~= "." and (parent == root or pack_at[parent]) then
            if is_pack[dir] then
                local pack = {
                    name = conf_value(read_file(dir .. "/modpack.conf"), "name") or folder,
                    folder = folder, parent = pack_at[parent], mods = {},
                }
                pack_at[dir] = pack
                packs[#packs + 1] = pack
            else
                local conf = read_file(dir .. "/mod.conf")
                local mod = {
                    name = conf_value(conf, "name") or folder,
                    folder = folder, dir = dir, pack = pack_at[parent],
                    depends = hard_depends(dir, conf),
                }
                -- Luanti won't load other names, and they'd confuse world.mt edits.
                if mod.name:match("^[%w_]+$") then
                    mods[#mods + 1] = mod
                    local pack = mod.pack
                    while pack do
                        pack.mods[#pack.mods + 1] = mod
                        pack = pack.parent
                    end
                end
            end
        end
    end
    return mods, packs
end

local function read_world()
    local text = read_file(WORLD_MT)
    if not text then return nil end
    local enabled = {}
    for line in text:gmatch("[^\r\n]+") do
        local name, value = line:match("^%s*load_mod_([%w_]+)%s*=%s*(.-)%s*$")
        if name then
            -- A mod path (mods/...) enables that copy of the mod.
            enabled[name] = core.is_yes(value) or value:find("/", 1, true) ~= nil
        end
    end
    return text, enabled
end

-- Everything known right now.
local function survey()
    local text, enabled = read_world()
    if not text then return nil end
    local mods, packs = scan(MODS_DIR)
    local by_name = {}
    for _, mod in ipairs(mods) do
        by_name[mod.name] = by_name[mod.name] or {}
        table.insert(by_name[mod.name], mod)
    end
    -- Mods in the game or the world's worldmods are always loaded.
    local always = {}
    local worldmods = scan(core.get_worldpath() .. "/worldmods")
    for _, list in ipairs({ scan(env.game.path .. "/mods"), worldmods }) do
        for _, mod in ipairs(list) do
            always[mod.name] = true
        end
    end
    return { text = text, enabled = enabled, mods = mods, packs = packs,
        by_name = by_name, always = always, worldmods = worldmods }
end

-- A mod or modpack by its name, else by its folder.
local function find(list, target)
    for _, key in ipairs({ "name", "folder" }) do
        for _, item in ipairs(list) do
            if item[key] == target then return item end
        end
    end
end

-- Sets load_mod_<name> for each name, leaving every other line alone.
local function write_world(text, names, value)
    if not write_file(BACKUP, text) then
        return false, "could not back up world.mt, nothing changed"
    end
    for _, name in ipairs(names) do
        local line = "load_mod_" .. name .. " = " .. value
        local found
        text, found = ("\n" .. text):gsub("\n[ \t]*load_mod_" .. name .. "[ \t]*=[^\r\n]*",
            "\n" .. line)
        text = text:sub(2)
        if found == 0 then
            if text ~= "" and text:sub(-1) ~= "\n" then text = text .. "\n" end
            text = text .. line .. "\n"
        end
    end
    if not write_file(WORLD_MT .. ".tmp", text) or not os_rename(WORLD_MT .. ".tmp", WORLD_MT) then
        return false, "could not write world.mt, nothing changed"
    end
    return true
end

-- Mods that ask for more than the sandbox allows must be listed in minetest.conf.
local function trust_warnings(mods)
    local warnings = {}
    local function listed(setting, name)
        for _, item in ipairs(split_list(core.settings:get(setting))) do
            if item == name then return true end
        end
        return false
    end
    for _, mod in ipairs(mods) do
        local code = read_file(mod.dir .. "/init.lua") or ""
        if code:find("request_insecure_environment", 1, true)
                and not listed("secure.trusted_mods", mod.name) then
            warnings[#warnings + 1] = "it may need trust: add " .. mod.name
                .. " to secure.trusted_mods in minetest.conf"
        end
        if code:find("request_http_api", 1, true) and not listed("secure.http_mods", mod.name)
                and not listed("secure.trusted_mods", mod.name) then
            warnings[#warnings + 1] = "it may need HTTP: add " .. mod.name
                .. " to secure.http_mods in minetest.conf"
        end
    end
    return warnings
end

local function names_of(mods)
    local names = {}
    for i, mod in ipairs(mods) do names[i] = mod.name end
    return names
end

local function list_lines(state, mods, indent)
    local lines = {}
    for _, mod in ipairs(mods) do
        lines[#lines + 1] = indent .. (state.enabled[mod.name] and "[on]  " or "[off] ") .. mod.name
    end
    table.sort(lines, function(a, b) return a:sub(#indent + 7) < b:sub(#indent + 7) end)
    return lines
end

local function list(state)
    local loose = {}
    for _, mod in ipairs(state.mods) do
        if not mod.pack then loose[#loose + 1] = mod end
    end
    local lines = list_lines(state, loose, "")
    for _, pack in ipairs(state.packs) do
        if not pack.parent then
            lines[#lines + 1] = pack.name .. " (modpack):"
            for _, line in ipairs(list_lines(state, pack.mods, "  ")) do
                lines[#lines + 1] = line
            end
        end
    end
    return true, "Installed mods:\n" .. table.concat(lines, "\n")
end

-- The mods meant by "<target> [<mod> ...|all]", or nil and what to answer.
local function select_mods(state, action, target, choices)
    local mod = find(state.mods, target)
    if mod then
        if #choices > 0 then
            return nil, false, target .. " is a single mod, not a modpack"
        end
        return { mod }
    end
    local pack = find(state.packs, target)
    if not pack then
        if state.always[target] then
            return nil, false, target .. " is part of the game or world and always loaded"
        end
        return nil, false, "no mod or modpack '" .. target .. "' is installed (see /update mods)"
    end
    if #choices == 0 and action == "enable" then
        return nil, true, ("%s is a modpack:\n%s\nName the mods to enable: /update enable %s <mod> ..."
            .. " (or: all)"):format(pack.name, table.concat(list_lines(state, pack.mods, "  "), "\n"),
            pack.name)
    end
    if #choices == 0 or (#choices == 1 and choices[1] == "all") then
        return pack.mods
    end
    local chosen = {}
    for _, name in ipairs(choices) do
        local inner = find(pack.mods, name)
        if not inner then
            return nil, false, "'" .. name .. "' is not in modpack " .. pack.name
        end
        chosen[#chosen + 1] = inner
    end
    return chosen
end

local function enable(state, selected)
    -- The chosen mods, then everything they need that isn't on yet.
    local queue, queued = {}, {}
    local function add(mod)
        if queued[mod.name] then return end
        queued[mod.name] = true
        queue[#queue + 1] = mod
    end
    for _, mod in ipairs(selected) do add(mod) end
    local i = 1
    while queue[i] do
        for _, dep in ipairs(queue[i].depends) do
            if not state.always[dep] and not state.enabled[dep] then
                if not state.by_name[dep] then
                    return false, queue[i].name .. " needs " .. dep
                        .. ", which isn't installed; nothing changed"
                end
                add(state.by_name[dep][1])
            end
        end
        i = i + 1
    end

    local changed = {}
    for _, mod in ipairs(queue) do
        if not state.enabled[mod.name] then
            if #state.by_name[mod.name] > 1 then
                return false, "more than one mod is called " .. mod.name .. "; nothing changed"
            end
            changed[#changed + 1] = mod
        end
    end
    if #changed == 0 then
        return true, "already enabled"
    end
    local ok, why = write_world(state.text, names_of(changed), "true")
    if not ok then return false, why end
    local lines = { "enabled: " .. table.concat(names_of(changed), ", ") }
    for _, warning in ipairs(trust_warnings(changed)) do
        lines[#lines + 1] = warning
    end
    lines[#lines + 1] = "restart the server to load the changes"
    return true, table.concat(lines, "\n")
end

local function disable(state, selected)
    local off, changed = {}, {}
    for _, mod in ipairs(selected) do
        if mod.name == env.modname then
            return false, "not disabling " .. env.modname
                .. ": you couldn't enable anything again from the game"
        end
        off[mod.name] = true
        if state.enabled[mod.name] then
            changed[#changed + 1] = mod
        end
    end
    if #changed == 0 then
        return true, "already disabled"
    end

    -- A server with a missing hard dependency doesn't start.
    local needed = {}
    local function check(mod)
        for _, dep in ipairs(mod.depends) do
            if off[dep] and state.enabled[dep] and not state.always[dep] then
                needed[#needed + 1] = mod.name .. " needs " .. dep
            end
        end
    end
    for _, mod in ipairs(state.mods) do
        if state.enabled[mod.name] and not off[mod.name] then check(mod) end
    end
    for _, mod in ipairs(state.worldmods) do check(mod) end
    if #needed > 0 then
        table.sort(needed)
        return false, "nothing changed, disable these first (or too):\n" .. table.concat(needed, "\n")
    end

    local ok, why = write_world(state.text, names_of(changed), "false")
    if not ok then return false, why end
    return true, "disabled: " .. table.concat(names_of(changed), ", ")
        .. "\nrestart the server to apply the changes"
end

local actions = { enable = enable, disable = disable }

-- words: the command's words, e.g. { "enable", "money", "um_core" }.
return function(player, words)
    local state = survey()
    if not state then
        return false, "could not read world.mt"
    end
    local action, target = words[1], words[2]
    if action == "mods" and not target then
        return list(state)
    end
    if not actions[action] or not target then
        return false, "Usage: /update mods | enable|disable <mod|modpack> [<mod> ...|all]"
    end
    local choices = { unpack(words, 3) }
    local selected, ok, answer = select_mods(state, action, target, choices)
    if not selected then
        return ok, answer
    end
    ok, answer = actions[action](state, selected)
    core.log(ok and "action" or "error", ("[%s] %s ran /update %s: %s")
        :format(env.modname, player, table.concat(words, " "), answer))
    return ok, answer
end
