-- Specs for the Raw Materials craft list panel in Materials.lua and the chat commands that need
-- a selected recipe. Run with: busted spec/materials_panel_spec.lua
-- The panel is built on the fake widgets from helpers.FakeUI, attached to a fake ProfessionsFrame.
-- C_Timer callbacks wait until Flush, so each action is followed by a Flush to render.

local helpers = require("helpers")

local GLOBALS = { "C_TradeSkillUI", "C_Item", "C_Timer", "CreateFrame", "Enum", "EventUtil", "ProfessionsFrame",
    "InCombatLockdown", "IsShiftKeyDown", "hooksecurefunc", "wipe" }

-- Recipes: 1 makes Bolt Stew from 2 bolts, 2 makes Thread Soup from 1 thread, 3 has no
-- readable reagents, 4 weaves a bolt from 3 thread (indexed only with opts.intermediates).
local BOLT, THREAD = 10, 20
local NAMES = { [1] = "Bolt Stew", [2] = "Thread Soup", [3] = "Broken Brew", [4] = "Weave Bolt" }
local REAGENTS = { [1] = { { BOLT, 2 } }, [2] = { { THREAD, 1 } }, [4] = { { THREAD, 3 } } }

local restore

-- opts: list (saved craft list), intermediates (index recipe 4 as the bolt recipe),
-- noFrame (no ProfessionsFrame at all until t.LoadProfessions), combat (loads in combat).
-- Returns a table with the addon, settings, ui, timer, frame, panel and helpers.
local function Setup(opts)
    opts = opts or {}
    local t = { shift = false, combat = opts.combat or false }
    t.ui = helpers.FakeUI()
    t.timer = helpers.FakeTimer()

    _G.Enum = { CraftingReagentType = { Modifying = 2, Finishing = 3 } }
    _G.InCombatLockdown = function() return t.combat end
    _G.IsShiftKeyDown = function() return t.shift end
    _G.hooksecurefunc = helpers.HookSecureFunc
    _G.C_Timer = t.timer.C_Timer
    _G.CreateFrame = t.ui.CreateFrame
    _G.wipe = helpers.Wipe
    _G.C_Item = {
        GetItemNameByID = function(id) return ({ [BOLT] = "Bolt", [THREAD] = "Thread" })[id] end,
        RequestLoadItemDataByID = function() end,
        GetItemCount = function() return 0 end,
        GetItemIconByID = function(id) return "icon" .. id end,
    }
    _G.C_TradeSkillUI = {
        GetAllRecipeIDs = function() return {} end,
        GetRecipeInfo = function(id) return NAMES[id] and { name = NAMES[id], learned = true } end,
        GetRecipeSchematic = function(id)
            local list = REAGENTS[id]
            if not list then return nil end
            local slots = {}
            for _, r in ipairs(list) do
                slots[#slots + 1] = { reagents = { { itemID = r[1] } }, quantityRequired = r[2], reagentType = 1 }
            end
            return { reagentSlotSchematics = slots }
        end,
        GetBaseProfessionInfo = function() return { professionID = 1 } end,
    }
    t.frame = not opts.noFrame and helpers.FakeProfessionsFrame(t.ui) or nil
    _G.ProfessionsFrame = t.frame
    _G.EventUtil = {
        ContinueOnAddOnLoaded = function(name, fn) t.waitsFor, t.onAddOnLoaded = name, fn end,
    }

    t.addon = helpers.FakeAddon({
        SetTooltip = function() end,
        AfterCombat = function(_, fn) t.afterCombat = fn end,
    })
    assert(loadfile("MaterialsCore.lua"))("EspiUtils", t.addon)
    assert(loadfile("Materials.lua"))("EspiUtils", t.addon)

    t.settings = { materials = { list = opts.list } }
    if opts.intermediates then
        t.settings.materials.recipes = {
            [BOLT] = { recipeID = 4, yield = 1, profession = 1, reagents = { { id = THREAD, qty = 3 } } },
        }
    end
    t.addon.InitializeMaterials(t.settings)
    t.timer.Flush()
    t.list = t.settings.materials.list
    -- The panels attached to the professions window: one, once it has loaded out of combat.
    function t.Panels()
        return t.frame and t.ui.Find({ kind = "Frame", parent = t.frame, template = "BackdropTemplate" }) or {}
    end
    t.panel = t.Panels()[1]
    -- The professions window loads after the addon.
    function t.LoadProfessions()
        t.frame = helpers.FakeProfessionsFrame(t.ui)
        _G.ProfessionsFrame = t.frame
        t.onAddOnLoaded()
        t.timer.Flush()
    end

    function t.Select(recipeID)
        t.frame.CraftingPage.SchematicForm:Init(recipeID and { recipeID = recipeID } or nil)
        t.timer.Flush()
    end
    function t.SetCreateCount(n)
        t.frame.CraftingPage.CreateMultipleInputBox:SetValue(n)
        t.timer.Flush()
    end
    function t.Click(widget)
        widget:Fire("OnClick")
        t.timer.Flush()
    end
    function t.Command(action, value)
        t.addon.HandleMaterialsCommand(action, value or "")
        t.timer.Flush()
    end
    -- Craft list row i: its name, -, count box, + and x.
    function t.Row(i)
        local minus = t.ui.Find({ kind = "Button", parent = t.panel, text = "-" })[i]
        assert(minus, "no craft list row " .. i)
        -- GetListRow creates the name font string right before the - button.
        local name = t.ui.created[minus.seq - 1]
        assert(name.kind == "FontString", "row name is not the widget before -")
        return {
            name = name,
            minus = minus,
            box = t.ui.Find({ kind = "EditBox", parent = t.panel })[i],
            plus = t.ui.Find({ kind = "Button", parent = t.panel, text = "+" })[i],
            remove = t.ui.Find({ kind = "Button", parent = t.panel, text = "x" })[i],
        }
    end
    -- Types text into a count box, leaving it focused.
    function t.Type(box, text)
        box:SetFocus()
        box:SetText(text)
    end
    -- Text of every visible font string (all are the panel's), in creation order.
    function t.VisibleTexts()
        local texts = {}
        for _, w in ipairs(t.ui.created) do
            if w.kind == "FontString" and w:IsVisible() then texts[#texts + 1] = w:GetText() end
        end
        return texts
    end
    function t.Shows(text)
        for _, s in ipairs(t.VisibleTexts()) do
            if s == text then return true end
        end
        return false
    end
    return t
end

describe("Materials panel", function()
    after_each(function()
        if restore then restore() end
        restore = nil
    end)

    local function Run(opts)
        restore = helpers.SaveGlobals(GLOBALS)
        return Setup(opts)
    end

    describe("Add selected", function()
        it("is disabled with no selected recipe", function()
            local t = Run()
            assert.is_false(t.panel.add:IsEnabled())
            t.Select(1)
            assert.is_true(t.panel.add:IsEnabled())
            t.Select(nil)
            assert.is_false(t.panel.add:IsEnabled())
        end)

        it("adds the selected recipe at the Create box count", function()
            local t = Run()
            t.Select(1)
            t.SetCreateCount(3)
            t.Click(t.panel.add)
            assert.same({ { recipeID = 1, count = 3, name = "Bolt Stew" } }, t.list)
            assert.equals("3", t.Row(1).box:GetText())
        end)

        it("adds that many more when clicked again", function()
            local t = Run()
            t.Select(1)
            t.SetCreateCount(3)
            t.Click(t.panel.add)
            t.Click(t.panel.add)
            assert.same({ { recipeID = 1, count = 6, name = "Bolt Stew" } }, t.list)
            assert.equals("6", t.Row(1).box:GetText())
        end)
    end)

    describe("- and +", function()
        local function Listed(count)
            return Run({ list = { { recipeID = 1, count = count, name = "Bolt Stew" } } })
        end

        it("change the count by 1", function()
            local t = Listed(5)
            t.Click(t.Row(1).plus)
            assert.equals(6, t.list[1].count)
            t.Click(t.Row(1).minus)
            t.Click(t.Row(1).minus)
            assert.equals(4, t.list[1].count)
            assert.equals("4", t.Row(1).box:GetText())
        end)

        it("change the count by 5 with shift", function()
            local t = Listed(10)
            t.shift = true
            t.Click(t.Row(1).plus)
            assert.equals(15, t.list[1].count)
            t.Click(t.Row(1).minus)
            t.Click(t.Row(1).minus)
            assert.equals(5, t.list[1].count)
        end)

        it("never take the count below 1", function()
            local t = Listed(1)
            t.Click(t.Row(1).minus)
            assert.equals(1, t.list[1].count)
            t.list[1].count = 3
            t.shift = true
            t.Click(t.Row(1).minus)
            assert.equals(1, t.list[1].count)
        end)

        it("never take the count above 9999", function()
            local t = Listed(9999)
            t.Click(t.Row(1).plus)
            assert.equals(9999, t.list[1].count)
            t.list[1].count = 9997
            t.shift = true
            t.Click(t.Row(1).plus)
            assert.equals(9999, t.list[1].count)
        end)
    end)

    describe("count box", function()
        local function Listed()
            return Run({ list = { { recipeID = 1, count = 4, name = "Bolt Stew" } } })
        end

        it("commits a typed number on Enter", function()
            local t = Listed()
            local box = t.Row(1).box
            t.Type(box, "12")
            box:Fire("OnEnterPressed")
            t.timer.Flush()
            assert.is_false(box:HasFocus())
            assert.equals(12, t.list[1].count)
            assert.equals("12", box:GetText())
        end)

        it("puts the saved count back for 0", function()
            local t = Listed()
            local box = t.Row(1).box
            t.Type(box, "0")
            box:Fire("OnEnterPressed")
            t.timer.Flush()
            assert.equals(4, t.list[1].count)
            assert.equals("4", box:GetText())
        end)

        it("puts the saved count back when empty", function()
            local t = Listed()
            local box = t.Row(1).box
            t.Type(box, "")
            box:Fire("OnEnterPressed")
            t.timer.Flush()
            assert.equals(4, t.list[1].count)
            assert.equals("4", box:GetText())
        end)

        it("puts the saved count back on Escape", function()
            local t = Listed()
            local box = t.Row(1).box
            t.Type(box, "77")
            box:Fire("OnEscapePressed")
            t.timer.Flush()
            assert.is_false(box:HasFocus())
            assert.equals(4, t.list[1].count)
            assert.equals("4", box:GetText())
        end)

        it("commits a typed count to its own entry when a row above is removed", function()
            local t = Run({ list = {
                { recipeID = 1, count = 1, name = "Bolt Stew" },
                { recipeID = 2, count = 1, name = "Thread Soup" },
            } })
            t.Type(t.Row(2).box, "7")
            t.Click(t.Row(1).remove)
            assert.same({ { recipeID = 2, count = 7, name = "Thread Soup" } }, t.list)
            assert.equals("Thread Soup", t.Row(1).name:GetText())
            assert.equals("7", t.Row(1).box:GetText())
            assert.is_false(t.Row(2).box:IsShown())
        end)
    end)

    describe("Clear", function()
        it("empties the list and disables the Clear button", function()
            local t = Run({ list = {
                { recipeID = 1, count = 1, name = "Bolt Stew" },
                { recipeID = 2, count = 1, name = "Thread Soup" },
            } })
            assert.is_true(t.panel.clear:IsEnabled())
            t.Click(t.panel.clear)
            assert.same({}, t.list)
            assert.equals(t.settings.materials.list, t.list)
            assert.is_false(t.panel.clear:IsEnabled())
            assert.is_false(t.Row(1).name:IsShown())
            assert.is_false(t.Row(2).box:IsShown())
        end)

        it("clears a focused count box's focus before clearing", function()
            local t = Run({ list = { { recipeID = 1, count = 1, name = "Bolt Stew" } } })
            local box = t.Row(1).box
            t.Type(box, "9")
            t.Click(t.panel.clear)
            assert.is_false(box:HasFocus())
            assert.same({}, t.list)
        end)
    end)

    describe("header", function()
        it("says Craft list with entries", function()
            local t = Run({ list = { { recipeID = 1, count = 2, name = "Bolt Stew" } } })
            t.Select(2)
            assert.equals("Craft list", t.panel.title:GetText())
        end)

        it("says Craft list when no entry can be read", function()
            local t = Run({ list = { { recipeID = 3, count = 2, name = "Broken Brew" } } })
            assert.equals("Craft list", t.panel.title:GetText())
        end)

        it("names the preview and its count with an empty list", function()
            local t = Run()
            t.Select(1)
            t.SetCreateCount(4)
            assert.equals("Bolt Stew x4", t.panel.title:GetText())
        end)

        it("says Raw materials with nothing to show", function()
            local t = Run()
            assert.equals("Raw materials", t.panel.title:GetText())
            t.Select(3)
            assert.equals("Raw materials", t.panel.title:GetText())
        end)
    end)

    describe("empty text", function()
        it("says when the craft list has no reagents", function()
            local t = Run({ list = { { recipeID = 3, count = 1, name = "Broken Brew" } } })
            assert.is_true(t.panel.empty:IsShown())
            assert.equals("No reagents found for the craft list.", t.panel.empty:GetText())
            assert.is_false(t.panel.columns:IsShown())
        end)

        it("says when the selected recipe has no reagents", function()
            local t = Run()
            t.Select(3)
            assert.is_true(t.panel.empty:IsShown())
            assert.equals("No reagents found for the selected recipe.", t.panel.empty:GetText())
        end)

        it("asks for a recipe when none is selected", function()
            local t = Run()
            assert.is_true(t.panel.empty:IsShown())
            assert.equals("Select a recipe to see its raw materials.", t.panel.empty:GetText())
        end)

        it("is hidden once there is a breakdown", function()
            local t = Run()
            t.Select(1)
            assert.is_false(t.panel.empty:IsShown())
            assert.is_true(t.panel.columns:IsShown())
            assert.is_true(t.Shows("Bolt"))
        end)
    end)

    it("greys entries the breakdown could not read", function()
        local t = Run({ list = {
            { recipeID = 1, count = 1, name = "Bolt Stew" },
            { recipeID = 3, count = 1, name = "Broken Brew" },
        } })
        assert.equals("Bolt Stew", t.Row(1).name:GetText())
        assert.equals("|cff999999Broken Brew|r", t.Row(2).name:GetText())
    end)

    describe("Craft in this order", function()
        local HEADING = "|cffffd100Craft in this order|r"

        it("is hidden for one entry with no intermediate steps", function()
            local t = Run({ list = { { recipeID = 1, count = 1, name = "Bolt Stew" } } })
            assert.is_false(t.Shows(HEADING))
            assert.is_true(t.Shows("Craft 1 x Bolt Stew"))
        end)

        it("shows with intermediate steps", function()
            local t = Run({ intermediates = true })
            t.Select(1)
            assert.is_true(t.Shows(HEADING))
            assert.is_true(t.Shows("Craft 2 x Bolt"))
            assert.is_true(t.Shows("Craft 1 x Bolt Stew"))
        end)

        it("shows with 2 or more listed entries", function()
            local t = Run({ list = {
                { recipeID = 1, count = 1, name = "Bolt Stew" },
                { recipeID = 2, count = 1, name = "Thread Soup" },
            } })
            assert.is_true(t.Shows(HEADING))
        end)

        it("goes away when the list drops to one entry", function()
            local t = Run({ list = {
                { recipeID = 1, count = 1, name = "Bolt Stew" },
                { recipeID = 2, count = 1, name = "Thread Soup" },
            } })
            t.Click(t.Row(2).remove)
            assert.is_false(t.Shows(HEADING))
        end)
    end)

    describe("Create box poll", function()
        it("refreshes when the Create box changes while the list is empty", function()
            local t = Run()
            t.Select(1)
            t.frame.CraftingPage.CreateMultipleInputBox.value = 4 -- no SetValue, so no hook
            t.panel:Fire("OnUpdate", 0.3)
            assert.equals(1, t.timer.pending())
            t.timer.Flush()
            assert.equals("Bolt Stew x4", t.panel.title:GetText())
        end)

        it("does not refresh while the list has entries", function()
            local t = Run({ list = { { recipeID = 1, count = 1, name = "Bolt Stew" } } })
            t.Select(1)
            t.frame.CraftingPage.CreateMultipleInputBox.value = 4
            t.panel:Fire("OnUpdate", 0.3)
            assert.equals(0, t.timer.pending())
        end)
    end)

    describe("closed professions window", function()
        it("skips renders while closed and refreshes when it opens again", function()
            local t = Run()
            t.Select(1)
            t.timer.Flush()
            t.frame:Hide()
            t.panel.title:SetText("stale")
            t.Select(1)
            t.timer.Flush()
            assert.equals("stale", t.panel.title:GetText())
            t.frame:Show()
            t.panel:Fire("OnShow")
            t.timer.Flush()
            assert.equals("Bolt Stew x1", t.panel.title:GetText())
        end)
    end)

    describe("attaching", function()
        it("waits for the professions window to load", function()
            local t = Run({ noFrame = true })
            assert.equals("Blizzard_Professions", t.waitsFor)
            t.LoadProfessions()
            assert.equals(1, #t.Panels())
        end)

        it("waits for combat to end", function()
            local t = Run({ combat = true })
            assert.equals(0, #t.Panels())
            t.combat = false
            t.afterCombat()
            assert.equals(1, #t.Panels())
        end)

        it("says nothing when the client has no professions window", function()
            local t = Run({ noFrame = true })
            t.onAddOnLoaded()
            assert.same({}, t.addon.messages)
        end)
    end)

    describe("combat", function()
        it("skips refreshes in combat and refreshes when combat ends", function()
            local t = Run()
            t.combat = true
            t.Select(1)
            assert.equals("Raw materials", t.panel.title:GetText())
            t.combat = false
            -- The addon's event frame is the one with an OnEvent handler and no parent.
            local events
            for _, w in ipairs(t.ui.created) do
                if w.parent == nil and w.scripts.OnEvent then events = w end
            end
            events:Fire("OnEvent", "PLAYER_REGEN_ENABLED")
            t.timer.Flush()
            assert.equals("Bolt Stew x1", t.panel.title:GetText())
        end)
    end)

    describe("chat", function()
        it("mats add adds the selected recipe at the Create box count", function()
            local t = Run()
            t.Select(1)
            t.SetCreateCount(2)
            t.Command("add")
            assert.same({ "added 2 x Bolt Stew (now 2)." }, t.addon.messages)
            assert.same({ { recipeID = 1, count = 2, name = "Bolt Stew" } }, t.list)
        end)

        it("mats add with a count adds that many more", function()
            local t = Run()
            t.Select(1)
            t.SetCreateCount(2)
            t.Command("add")
            t.Command("add", "5")
            assert.equals("added 5 x Bolt Stew (now 7).", t.addon.messages[2])
            assert.equals(7, t.list[1].count)
            assert.equals("7", t.Row(1).box:GetText())
        end)

        it("mats add with a count that isn't a number uses the Create box", function()
            local t = Run()
            t.Select(1)
            t.SetCreateCount(4)
            t.Command("add", "lots")
            assert.same({ "added 4 x Bolt Stew (now 4)." }, t.addon.messages)
        end)

        it("mats add rounds a fractional count down", function()
            local t = Run()
            t.Select(1)
            t.Command("add", "2.7")
            assert.same({ "added 2 x Bolt Stew (now 2)." }, t.addon.messages)
        end)

        it("mats add asks for a recipe when none is selected", function()
            local t = Run()
            t.Command("add", "3")
            assert.same({ "open a profession and select a recipe first." }, t.addon.messages)
            assert.same({}, t.list)
        end)

        it("mats add asks for a profession when the window is closed", function()
            local t = Run()
            t.Select(1)
            t.frame:Hide()
            t.Command("add")
            assert.same({ "open a profession and select a recipe first." }, t.addon.messages)
            assert.same({}, t.list)
        end)

        it("mats add asks for a profession when there is no ProfessionsFrame", function()
            local t = Run({ noFrame = true })
            t.Command("add")
            assert.same({ "open a profession and select a recipe first." }, t.addon.messages)
        end)

        it("mats <count> prints the selected recipe even when the list has entries", function()
            local t = Run({ list = { { recipeID = 2, count = 1, name = "Thread Soup" } } })
            t.Select(1)
            t.Command("3")
            assert.same({ "Bolt Stew x3:", "  Bolt: need 6, have 0, short 6", "  Craft 3 x Bolt Stew" },
                t.addon.messages)
        end)

        it("mats with no count prints the selected recipe at the Create box count", function()
            local t = Run()
            t.Select(1)
            t.SetCreateCount(2)
            t.Command("")
            assert.equals("Bolt Stew x2:", t.addon.messages[1])
        end)

        it("mats <count> says when the selected recipe has no reagents", function()
            local t = Run()
            t.Select(3)
            t.Command("2")
            assert.same({ "no reagents found for the selected recipe." }, t.addon.messages)
        end)

        it("mats <count> asks for a recipe when none is selected", function()
            local t = Run()
            t.Command("3")
            assert.same({ "open a profession and select a recipe first." }, t.addon.messages)
        end)
    end)
end)
