-- Unit specs for MinimapButton.lua, run with: busted spec/minimapbutton_spec.lua
-- The file is loaded with a fake addon and no frame stubs: nothing in it touches a frame
-- until EspiUtils.InitMinimapButton runs. The InitMinimapButton specs stub frames with
-- catch-all tables.

local helpers = require("helpers")

local EPSILON = 1e-9

local addon
local refreshes

local function Load()
    refreshes = 0
    addon = helpers.FakeAddon({ RefreshOptions = function() refreshes = refreshes + 1 end })
    assert(loadfile("MinimapButton.lua"))("EspiUtils", addon)
    return addon.MinimapButton
end

-- A frame stand-in: every method is a no-op except Show/Hide (tracked in shown),
-- GetWidth and CreateTexture.
local function StubFrame()
    return setmetatable({ shown = true }, { __index = function(_, key)
        if key == "Hide" then return function(self) self.shown = false end end
        if key == "Show" then return function(self) self.shown = true end end
        if key == "GetWidth" then return function() return 140 end end
        if key == "CreateTexture" then return function() return StubFrame() end end
        return function() end
    end })
end

describe("MinimapButton", function()
    local button
    before_each(function() button = Load() end)

    describe("PositionFor", function()
        it("puts 0 degrees on the right", function()
            local x, y = button.PositionFor(0, 10)
            assert.is_near(10, x, EPSILON)
            assert.is_near(0, y, EPSILON)
        end)

        it("puts 90 degrees at the top", function()
            local x, y = button.PositionFor(90, 10)
            assert.is_near(0, x, EPSILON)
            assert.is_near(10, y, EPSILON)
        end)

        it("puts 225 degrees at the bottom left", function()
            local x, y = button.PositionFor(225, 10)
            local d = 10 / math.sqrt(2)
            assert.is_near(-d, x, EPSILON)
            assert.is_near(-d, y, EPSILON)
        end)
    end)

    -- Before InitMinimapButton there is no frame, so these only change the settings.
    describe("SetShown and ResetPosition", function()
        it("SetShown stores hide as the opposite of on", function()
            button.SetShown(false)
            assert.is_true(button.GetSettings().hide)
            button.SetShown(true)
            assert.is_false(button.GetSettings().hide)
        end)

        it("ResetPosition puts the angle back to the default", function()
            button.GetSettings().angle = 10
            button.ResetPosition()
            assert.equal(225, button.GetSettings().angle)
        end)

        it("both refresh the options pages", function()
            button.SetShown(false)
            assert.equal(1, refreshes)
            button.ResetPosition()
            assert.equal(2, refreshes)
        end)
    end)

    describe("InitMinimapButton", function()
        local restore, made
        before_each(function()
            restore = helpers.SaveGlobals({ "CreateFrame", "Minimap" })
            made = {}
            _G.CreateFrame = function()
                local f = StubFrame()
                made[#made + 1] = f
                return f
            end
            _G.Minimap = StubFrame()
        end)
        after_each(function() restore() end)

        it("creates account.minimap with the defaults and shows the button", function()
            local account = {}
            addon.InitMinimapButton(account)
            assert.equal(account.minimap, button.GetSettings())
            assert.same({ hide = false, angle = 225 }, account.minimap)
            assert.is_true(made[1].shown)
        end)

        it("keeps saved settings and hides the button when hide is set", function()
            local account = { minimap = { hide = true, angle = 90 } }
            addon.InitMinimapButton(account)
            assert.same({ hide = true, angle = 90 }, button.GetSettings())
            assert.is_false(made[1].shown)
        end)

        it("resets values of the wrong type to the defaults", function()
            local account = { minimap = { hide = "yes", angle = "left" } }
            addon.InitMinimapButton(account)
            assert.same({ hide = false, angle = 225 }, account.minimap)
        end)

        it("replaces a minimap value that isn't a table", function()
            local account = { minimap = true }
            addon.InitMinimapButton(account)
            assert.same({ hide = false, angle = 225 }, account.minimap)
        end)
    end)
end)
