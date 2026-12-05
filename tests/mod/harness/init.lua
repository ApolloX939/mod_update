-- Runs the /update command named by the test_command setting, then shuts down.
core.after(0.5, function()
    local param = core.settings:get("test_command")
    local ok, msg = core.registered_chatcommands.update.func("tester", param)
    core.log("action", "[harness] " .. tostring(ok) .. " " .. tostring(msg))
    core.after(7, core.request_shutdown)
end)
