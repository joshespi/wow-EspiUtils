-- Shared helpers for the specs. Loaded with require "helpers" (see .busted, lpath).
local M = {}

-- Captures _G[name] for each name; the returned function puts them all back, nil included.
function M.SaveGlobals(names)
    local saved = {}
    for _, name in ipairs(names) do saved[name] = _G[name] end
    return function()
        for _, name in ipairs(names) do _G[name] = saved[name] end
    end
end

-- A fake addon namespace with the real shared helpers from Util.lua and a stubbed Printer.
-- extra's keys replace them. Printer() returns a print function that appends each line to
-- addon.messages.
function M.FakeAddon(extra)
    local addon = { messages = {} }
    addon.Printer = function()
        return function(msg) addon.messages[#addon.messages + 1] = msg end
    end
    assert(loadfile("Util.lua"))("EspiUtils", addon)
    for k, v in pairs(extra or {}) do addon[k] = v end
    return addon
end

-- Materials breakdown lookups by item ID: the raw row and the craft step, or nil.
function M.RowOf(result, id)
    for _, row in ipairs(result.raw) do if row.id == id then return row end end
end
function M.StepOf(result, id)
    for _, step in ipairs(result.steps) do if step.id == id then return step end end
end

return M
