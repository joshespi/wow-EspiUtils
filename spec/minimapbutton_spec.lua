-- Unit specs for MinimapButton.lua, run with: busted spec/minimapbutton_spec.lua
-- The file is loaded with a fake addon and no frame stubs: nothing in it touches a frame
-- until EspiUtils.InitMinimapButton runs. The InitMinimapButton specs stub frames with
-- helpers.FakeUI.

local helpers = require("helpers")

local EPSILON = 1e-9

local addon

local function Noop() end

local function Load()
    addon = helpers.FakeAddon()
    assert(loadfile("MinimapButton.lua"))("EspiUtils", addon)
    return addon.MinimapButton
end

-- helpers.FakeUI with the minimap and the few button methods only this file needs. A method
-- the fake lacks, a misspelled one included, raises an error.
local function StubUI()
    local ui = helpers.FakeUI()
    local minimap = ui.New("Minimap")
    function minimap.GetWidth() return 140 end
    _G.Minimap = minimap
    _G.CreateFrame = function(kind, name, parent, template)
        local w = ui.CreateFrame(kind, name, parent, template)
        w.SetFrameLevel, w.RegisterForClicks, w.SetHighlightTexture = Noop, Noop, Noop
        return w
    end
    return ui, minimap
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

    end)

    describe("InitMinimapButton", function()
        local restore, ui
        before_each(function()
            restore = helpers.SaveGlobals({ "CreateFrame", "Minimap" })
            ui = StubUI()
        end)
        after_each(function() restore() end)

        local function Button() return ui.Find({ kind = "Button" })[1] end

        it("creates account.minimap with the defaults and shows the button", function()
            local account = {}
            addon.InitMinimapButton(addon.SubTable(account, "minimap"))
            assert.equal(account.minimap, button.GetSettings())
            assert.same({ hide = false, angle = 225 }, account.minimap)
            assert.is_true(Button().shown)
        end)

        it("keeps saved settings and hides the button when hide is set", function()
            local account = { minimap = { hide = true, angle = 90 } }
            addon.InitMinimapButton(addon.SubTable(account, "minimap"))
            assert.same({ hide = true, angle = 90 }, button.GetSettings())
            assert.is_false(Button().shown)
        end)

        it("resets values of the wrong type to the defaults", function()
            local account = { minimap = { hide = "yes", angle = "left" } }
            addon.InitMinimapButton(addon.SubTable(account, "minimap"))
            assert.same({ hide = false, angle = 225 }, account.minimap)
        end)

        it("replaces a minimap value that isn't a table", function()
            local account = { minimap = true }
            addon.InitMinimapButton(addon.SubTable(account, "minimap"))
            assert.same({ hide = false, angle = 225 }, account.minimap)
        end)
    end)

    describe("dragging", function()
        local restore, frame, cursorX, cursorY, account

        -- The minimap is centred on (100, 100) at half scale, so the cursor's screen position
        -- is halved.
        before_each(function()
            restore = helpers.SaveGlobals({ "CreateFrame", "Minimap", "GetCursorPosition", "GameTooltip" })
            local ui, minimap = StubUI()
            minimap.cx, minimap.cy, minimap.scale = 100, 100, 0.5
            _G.GetCursorPosition = function() return cursorX, cursorY end
            _G.GameTooltip = ui.New("GameTooltip")
            account = {}
            addon.InitMinimapButton(addon.SubTable(account, "minimap"))
            frame = ui.Find({ kind = "Button" })[1]
        end)
        after_each(function() restore() end)

        local function DragTo(x, y)
            cursorX, cursorY = x, y
            frame.scripts.OnUpdate(frame)
        end

        it("sets and saves the angle towards the cursor, and moves the button", function()
            frame.scripts.OnDragStart(frame)
            DragTo(50, 60)
            assert.is_near(90, account.minimap.angle, EPSILON)
            assert.equal("CENTER", frame.points[1][1])
            assert.is_near(0, frame.points[1][4], EPSILON)
            assert.is_near(80, frame.points[1][5], EPSILON)
            DragTo(50, 40) -- below the centre: kept in 0 to 360
            assert.is_near(270, account.minimap.angle, EPSILON)
            assert.is_near(-80, frame.points[1][5], EPSILON)
        end)

        it("stops following the cursor when the drag ends", function()
            frame.scripts.OnDragStart(frame)
            DragTo(60, 50)
            frame.scripts.OnDragStop(frame)
            assert.is_nil(frame.scripts.OnUpdate)
            assert.is_near(0, account.minimap.angle, EPSILON)
        end)
    end)
end)
