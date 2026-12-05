-- Runs the /update command named by the test_command setting, then shuts down.
core.after(0.5, function()
    local param = core.settings:get("test_command")
    if param then
        local ok, msg = core.registered_chatcommands.update.func("tester", param)
        core.log("action", "[harness] " .. tostring(ok) .. " " .. tostring(msg))
    end
    for _, name in ipairs(core.get_modnames()) do
        core.log("action", "[harness] loaded " .. name .. ";")
    end
    core.after(tonumber(core.settings:get("test_wait")) or 7, core.request_shutdown)
end)
