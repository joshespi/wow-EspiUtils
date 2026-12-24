-- Unit specs for opening the settings window in Options.lua, run with: busted spec/options_spec.lua
-- The pages themselves are checked in game.

local helpers = require("helpers")

describe("OpenOptions", function()
    local restore, addon, off

    before_each(function()
        restore = helpers.SaveGlobals({ "CreateFrame", "InCombatLockdown", "Settings" })
        off = {}
        _G.CreateFrame = helpers.FakeUI().CreateFrame
        _G.InCombatLockdown = function() return false end
        _G.Settings = nil
        addon = helpers.FakeAddon({
            ready = {},
            PrintModuleOff = function(key) off[#off + 1] = key end,
        })
        assert(loadfile("Options.lua"))("EspiUtils", addon)
    end)
    after_each(function() restore() end)

    -- The minimap button and the addon compartment call it directly, without the command's check.
    it("says why the settings window is off instead of doing nothing", function()
        addon.OpenOptions()
        addon.OpenOptions("food")
        assert.same({ "options", "options" }, off)
        assert.same({}, addon.messages)
    end)
end)
