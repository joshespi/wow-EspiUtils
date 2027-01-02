-- Unit specs for the settings window (Options.lua and the Options*.lua files it uses), run with: busted spec/options_spec.lua
-- How the pages look is checked in game.

local helpers = require("helpers")

-- The widget methods the settings pages need on top of helpers.FakeUI.
local function PageUI()
    local ui = helpers.FakeUI()
    local New = ui.New
    local function Noop() end
    function ui.New(...)
        local w = New(...)
        for _, name in ipairs({ "SetScrollChild", "SetHitRectInsets", "SetFontObject", "HighlightText",
            "SetCursorPosition", "SetColorTexture", "SetHighlightTexture", "SetAlpha", "SetTextColor" }) do
            w[name] = Noop
        end
        function w:HookScript(event, handler) self.scripts[event] = handler end
        function w:GetStringHeight() return 14 end
        function w:GetStringWidth() return 10 end
        function w:SetChecked(on) self.checked = on and true or false end
        function w:GetChecked() return self.checked end
        function w:GetParent() return self.parent end
        -- A spec places a widget by setting these.
        function w:GetTop() return self.top end
        function w:GetBottom() return self.bottom end
        function w:GetLeft() return self.left end
        function w:GetRight() return self.right end
        function w:GetVerticalScroll() return 0 end
        return w
    end
    return ui
end

-- Loads the settings files into addon, in TOC order.
local function LoadOptions(addon)
    for _, file in ipairs({ "OptionsKit.lua", "OptionsBags.lua", "OptionsMouseover.lua", "Options.lua" }) do
        assert(loadfile(file))("EspiUtils", addon)
    end
end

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
        LoadOptions(addon)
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

describe("settings pages", function()
    local restore, addon, ui, pages, opened, inCombat

    before_each(function()
        restore = helpers.SaveGlobals({ "CreateFrame", "InCombatLockdown", "Settings", "GetCursorPosition", "geterrorhandler",
            "strtrim", "UIParent", "UISpecialFrames", "C_Timer", "GetTime", "GetServerTime", "CopyTable",
            "ChatFrameUtil", "ChatEdit_InsertLink", "hooksecurefunc" })
        _G.geterrorhandler = function() return error end
        ui, pages, opened, inCombat = PageUI(), {}, {}, false
        _G.CreateFrame = ui.CreateFrame
        _G.InCombatLockdown = function() return inCombat end
        -- Keeps each registered page by title; a category's ID is that title.
        local function Category(page, title)
            pages[title] = page
            return { GetID = function() return title end }
        end
        _G.Settings = {
            RegisterCanvasLayoutCategory = Category,
            RegisterCanvasLayoutSubcategory = function(_, page, title) return Category(page, title) end,
            RegisterAddOnCategory = function() end,
            OpenToCategory = function(id) opened[#opened + 1] = id end,
        }
        addon = helpers.FakeAddon({
            ready = { options = true },
            ModuleOffText = function(key) return key .. " didn't start" end,
        })
        assert(loadfile("BagPlan.lua"))("EspiUtils", addon)
        LoadOptions(addon)
    end)
    after_each(function() restore() end)

    -- A Food module that records resets and rejects a lead outside its range.
    local function FakeFood()
        local food = { MAX_LEAD = 600, resets = 0, settings = { enabled = false, hideResting = false, lead = 60 } }
        function food.GetSettings() return food.settings end
        function food.SetEnabled(on) food.settings.enabled = on end
        function food.SetHideResting(on) food.settings.hideResting = on end
        function food.SetLead(value)
            if value < 0 or value > food.MAX_LEAD then return false end
            food.settings.lead = value
        end
        function food.Preview() return true end
        function food.ResetDefaults()
            food.resets = food.resets + 1
            food.settings = { enabled = true, hideResting = true, lead = 300 }
        end
        addon.Food = food
        addon.ready.food = true
        return food
    end

    it("shows only the reason on the page of a module that is off", function()
        addon.InitializeOptions()
        local before = #ui.created
        pages["Food Reminder"]:Fire("OnShow")

        local texts = {}
        for i = before + 1, #ui.created do
            local w = ui.created[i]
            assert.is_not.equal("CheckButton", w.kind)
            assert.is_not.equal("Button", w.kind)
            assert.is_not.equal("EditBox", w.kind)
            if w.kind == "FontString" then texts[#texts + 1] = w.text end
        end
        assert.same({ "Food Reminder", "|cffff6060Off:|r food didn't start" }, texts)
    end)

    it("builds a page that was never shown before resetting it from Defaults", function()
        local food = FakeFood()
        addon.InitializeOptions()
        assert.same({}, ui.Find({ kind = "EditBox" }))

        pages["Food Reminder"].OnDefault()

        assert.equal(1, food.resets)
        local boxes = ui.Find({ kind = "EditBox" })
        assert.equal(1, #boxes)
        assert.equal("300", boxes[1]:GetText())
        for _, check in ipairs(ui.Find({ kind = "CheckButton" })) do
            assert.is_true(check:GetChecked())
        end
    end)

    it("restores the saved value after an out-of-range number", function()
        local food = FakeFood()
        addon.InitializeOptions()
        pages["Food Reminder"]:Fire("OnShow")
        local box = ui.Find({ kind = "EditBox" })[1]

        box:SetFocus()
        box:SetText("999")
        box:Fire("OnEnterPressed")

        assert.equal(60, food.settings.lead)
        assert.equal("60", box:GetText())
        assert.same({ "Expiry warning (seconds, 0 = missing only): Whole number from 0 to 600." }, addon.messages)
    end)

    describe("built with every module ready", function()
        local calls

        -- A module whose functions record their name and arguments in calls.
        local function Recorder(name, settings, extra)
            local module = { GetSettings = function() return settings end }
            for key, value in pairs(extra or {}) do module[key] = value end
            return setmetatable(module, { __index = function(_, key)
                return function(...)
                    calls[#calls + 1] = { name .. "." .. key, ... }
                    return true
                end
            end })
        end

        before_each(function()
            calls = {}
            FakeFood()
            addon.Rebuff = Recorder("Rebuff", { enabled = true, hideResting = true, lead = 120 },
                { MAX_LEAD = 600, HasBuffs = function() return true end })
            addon.Timed = Recorder("Timed", nil, {
                MAX_MINUTES = 180,
                List = function() return { { command = "water", title = "Drink water" } } end,
                Get = function() return { enabled = true, minutes = 25 } end,
            })
            addon.QuestSort = Recorder("QuestSort", { enabled = false, order = "desc" })
            addon.Materials = Recorder("Materials", { enabled = true, showPanel = true })
            addon.Bewsh = Recorder("Bewsh", { enabled = false }, { Story = "Story." })
            addon.Thanks = Recorder("Thanks", { enabled = true })
            addon.General = Recorder("General", { sound = true, clickFix = true }, { MAX_SNOOZE = 60,
                SoundLabel = function() return "Raid warning" end,
                GetSnooze = function() return 5 end })
            addon.MinimapButton = Recorder("MinimapButton", { hide = false })
            addon.Banner = Recorder("Banner")
            for _, key in ipairs({ "rebuff", "timed", "quests", "materials", "bewsh", "thanks", "minimap" }) do
                addon.ready[key] = true
            end
            addon.InitializeOptions()
        end)

        -- Shows the page called title and returns its widgets of a kind.
        local function Show(title, kind)
            local before, found = #ui.created, {}
            pages[title]:Fire("OnShow")
            for i = before + 1, #ui.created do
                if ui.created[i].kind == kind then found[#found + 1] = ui.created[i] end
            end
            return found
        end

        it("steps the sound from its button and shows the new name", function()
            local label = "Raid warning"
            addon.General.SoundLabel = function() return label end
            addon.General.NextSound = function() label = "Ready check" end
            Show("Espi Utils", "Button")
            local button = ui.Find({ kind = "Button", text = "Sound: Raid warning" })[1]
            button:Fire("OnClick")
            assert.equal("Sound: Ready check", button:GetText())
        end)

        local function Click(check, on)
            check:SetChecked(on)
            check:Fire("OnClick")
            return calls[#calls]
        end

        it("ticks each page's checks from the saved settings", function()
            for title, expected in pairs({
                ["Class Rebuff"] = { true, true },
                ["Timed Reminders"] = { true },
                ["Quest Tracker"] = { false, true },
                ["Raw Materials"] = { true, true, false, false, false, false },
                ["Boosh (Level Up)"] = { false, false, false },
                ["Buff Thanks"] = { true },
                -- the feature rows, then the reminder options and the minimap button
                ["Espi Utils"] = { false, true, true, true, true, false, false, true, false, true,
                    true, false, false, false, true, true },
            }) do
                local ticked = {}
                for i, check in ipairs(Show(title, "CheckButton")) do ticked[i] = check:GetChecked() end
                assert.same(expected, ticked, title)
            end
        end)

        it("passes a click on a check to its module", function()
            assert.same({ "Timed.SetEnabled", "water", false }, Click(Show("Timed Reminders", "CheckButton")[1], false))
            assert.same({ "QuestSort.SetOrder", "asc" }, Click(Show("Quest Tracker", "CheckButton")[2], false))
            assert.same({ "Materials.Set", "countBank", true }, Click(Show("Raw Materials", "CheckButton")[3], true))
            assert.same({ "Bewsh.Set", "guild", true }, Click(Show("Boosh (Level Up)", "CheckButton")[2], true))
            assert.same({ "Thanks.SetEnabled", false }, Click(Show("Buff Thanks", "CheckButton")[1], false))
            local main = Show("Espi Utils", "CheckButton")
            local function Labelled(label)
                for _, check in ipairs(main) do
                    if check.label and check.label:GetText() == label then return check end
                end
            end
            assert.same({ "General.Set", "hideMounted", true }, Click(Labelled("Hide while mounted"), true))
            assert.same({ "MinimapButton.SetShown", false }, Click(Labelled("Show minimap button"), false))
        end)

        -- The main page's feature row called name.
        local function Feature(name)
            for _, w in ipairs(ui.created) do
                if w.title and w.title:GetText() == name then return w end
            end
        end

        -- Shows the main page with every feature's module ready.
        local function ShowFeatures()
            addon.Bags = Recorder("Bags", { enabled = true })
            addon.ready.bags, addon.ready.custom, addon.ready.mouseover = true, true, true
            Show("Espi Utils", "Frame")
        end

        it("switches each feature through its module's setter", function()
            ShowFeatures()
            for name, call in pairs({
                ["Class Rebuff"] = { "Rebuff.SetEnabled", false },
                ["Posture"] = { "Timed.SetEnabled", "posture", false },
                ["Water"] = { "Timed.SetEnabled", "water", false },
                ["Stand up"] = { "Timed.SetEnabled", "standup", false },
                ["Bag Rules"] = { "Bags.Set", "enabled", false },
                ["Quest Tracker"] = { "QuestSort.SetEnabled", false },
                ["Raw Materials"] = { "Materials.SetEnabled", false },
                ["Boosh"] = { "Bewsh.Set", "enabled", false },
                ["Buff Thanks"] = { "Thanks.SetEnabled", false },
            }) do
                local check = Feature(name).check
                check:SetChecked(false)
                calls = {}
                check:Fire("OnClick")
                assert.same(call, calls[1], name)
            end
            Click(Feature("Food Reminder").check, true)
            assert.is_true(addon.Food.settings.enabled)
        end)

        it("opens each feature's page", function()
            ShowFeatures()
            for _, name in ipairs({ "Food Reminder", "Water", "Custom reminders", "Mouseover Macros", "Boosh",
                "Buff Thanks" }) do
                Feature(name).open:Fire("OnClick")
            end
            assert.same({ "Food Reminder", "Timed Reminders", "Timed Reminders", "Mouseover Macros",
                "Boosh (Level Up)", "Buff Thanks" }, opened)
            assert.is_nil(Feature("Custom reminders").check)
            assert.is_nil(Feature("Mouseover Macros").check)
        end)

        it("greys a feature whose module is off without calling into it", function()
            addon.ready.food, addon.ready.rebuff, addon.ready.timed = nil, nil, nil
            addon.Food, addon.Rebuff, addon.Timed = nil, nil, nil
            local shown = {}
            addon.ShowTooltip = function(owner, _, text) shown[owner] = text end
            Show("Espi Utils", "Frame")
            addon.RefreshOptions()
            for name, key in pairs({ ["Food Reminder"] = "food", ["Class Rebuff"] = "rebuff", ["Water"] = "timed",
                ["Bag Rules"] = "bags" }) do
                local row = Feature(name)
                assert.is_false(row.check.enabled, name)
                assert.is_false(row.check:GetChecked(), name)
                assert.is_nil(row.check.scripts.OnClick, name)
                row:Fire("OnEnter")
                row.check:Fire("OnEnter")
                assert.equal(key .. " didn't start", shown[row])
                assert.is_true(row.mouse) -- or its tooltip never shows
                assert.equal(key .. " didn't start", shown[row.check])
            end
        end)

        it("has no switch for a class without tracked buffs", function()
            addon.Rebuff.HasBuffs = function() return false end
            ShowFeatures()
            assert.is_nil(Feature("Class Rebuff").check)
        end)

        it("updates the open main page after a chat command", function()
            local restoreSlash = helpers.SaveGlobals({ "SlashCmdList", "strtrim", "SLASH_ESPIUTILS1",
                "SLASH_ESPIUTILS2", "SLASH_ESPIUTILS_BAGS1", "SLASH_ESPIUTILS_BAGS2", "SLASH_ESPIUTILS_MO1",
                "SLASH_ESPIUTILS_MO2", "EspiUtils_OnCompartmentClick", "EspiUtils_OnCompartmentEnter",
                "EspiUtils_OnCompartmentLeave" })
            _G.SlashCmdList, _G.strtrim = {}, helpers.Strtrim
            Show("Espi Utils", "Frame")
            local ready = addon.ready
            -- The help lines read these while loading; a Recorder would answer with a function.
            for _, key in ipairs({ "Rebuff", "Timed", "QuestSort", "Materials", "Bewsh", "Thanks" }) do addon[key].Usage = "" end
            assert(loadfile("EspiUtils.lua"))("EspiUtils", addon)
            addon.ready = ready
            addon.HandleFoodCommand = function(action) addon.Food.SetEnabled(action == "on") end
            assert.is_false(Feature("Food Reminder").check:GetChecked())
            _G.SlashCmdList.ESPIUTILS("food on")
            assert.is_true(Feature("Food Reminder").check:GetChecked())
            restoreSlash()
        end)

        describe("custom reminders", function()
            local BLANK = { "", "", "30" }
            local boxes

            before_each(function()
                local clock = helpers.FakeClock(0)
                _G.C_Timer, _G.GetTime, _G.GetServerTime = clock.C_Timer, clock.GetTime, clock.GetTime
                _G.CopyTable = helpers.CopyTable
                addon.General.MAX_SNOOZE = 60
                assert(loadfile("TimedReminders.lua"))("EspiUtils", addon)
                addon.Timed = Recorder("Timed", nil, { MAX_MINUTES = 180, List = function() return {} end })
            end)

            local function Open(list)
                addon.InitializeCustomReminders(list or {})
                addon.ready.custom = true
                boxes = {}
                for _, box in ipairs(Show("Timed Reminders", "EditBox")) do
                    if box.Commit then boxes[#boxes + 1] = box end
                end
                assert.equal(15, #boxes)
            end
            -- The title, text and minutes boxes of a row.
            local function Row(id)
                local texts = {}
                for i = 1, 3 do texts[i] = boxes[(id - 1) * 3 + i]:GetText() end
                return texts
            end
            local function Type(id, field, text)
                local box = boxes[(id - 1) * 3 + field]
                box:SetFocus()
                box:SetText(text)
                return box
            end
            local function Press(label, id) ui.Find({ kind = "Button", text = label })[id]:Fire("OnClick") end
            local function Check(id) return ui.Find({ kind = "CheckButton" })[id] end

            it("saves a box when it loses the focus, and keeps a row without a title", function()
                Open()
                assert.same(BLANK, Row(2))
                Type(2, 2, "Fresh water"):ClearFocus()
                assert.same({ "", "Fresh water", "30" }, Row(2))
                assert.is_false(Check(2):GetChecked())
                addon.RefreshOptions()
                assert.same({ "", "Fresh water", "30" }, Row(2))
                Type(2, 1, " Cat "):ClearFocus()
                assert.same({ "Cat", "Fresh water", "30" }, Row(2))
                assert.is_true(Check(2):GetChecked())
            end)

            it("doesn't overwrite a box being typed in", function()
                Open()
                Type(1, 1, "Half a ti")
                addon.RefreshOptions()
                assert.equal("Half a ti", Row(1)[1])
            end)

            it("shows a typed | as typed and doesn't escape it again on each save", function()
                local list = {}
                Open(list)
                Type(1, 1, "a||b"):ClearFocus() -- the client's text for a typed a|b
                assert.equal("a|b", list[1].title)
                assert.equal("a||b", Row(1)[1])
                Type(1, 1, "a||bc"):ClearFocus()
                assert.equal("a|bc", list[1].title)
            end)

            it("restores minutes out of range and says the range", function()
                Open()
                Type(1, 3, "181"):Fire("OnEnterPressed")
                assert.equal("30", Row(1)[3])
                assert.same({ "Minutes: Whole number from 1 to 180." }, addon.messages)
            end)

            it("saves what is typed before a click, and clears only its own row", function()
                local list = {}
                Open(list)
                Type(1, 1, "Cat")
                Press("Preview", 1)
                assert.equal("Banner.Preview", calls[#calls][1])
                Type(2, 1, "Dog")
                Check(2):SetChecked(false)
                Check(2):Fire("OnClick")
                assert.is_false(list[2].enabled)
                Type(1, 2, "typed, not saved")
                Press("Clear", 1)
                assert.same(BLANK, Row(1))
                assert.equal(1, #list)
                assert.same({ "Dog", "", "30" }, Row(2))
            end)

            it("asks for a title instead of previewing or enabling an empty row", function()
                Open()
                Press("Preview", 3)
                assert.same({ "Custom reminder 3 needs a title first." }, addon.messages)
                Check(3):SetChecked(true)
                Check(3):Fire("OnClick")
                assert.is_false(Check(3):GetChecked())
            end)

            it("shows each module's part of the page while the other is off", function()
                addon.ready.timed = nil
                Open()
                assert.equal(1, #ui.Find({ text = "|cffff6060Off:|r timed didn't start" }))
            end)

            it("says why the custom reminders are off below the built-in ones", function()
                Show("Timed Reminders", "EditBox")
                assert.equal(1, #ui.Find({ text = "|cffff6060Off:|r custom didn't start" }))
                assert.equal(1, #ui.Find({ kind = "Button", text = "Reset to defaults" }))
            end)
        end)

        it("says so when the class has no tracked buffs", function()
            addon.Rebuff.HasBuffs = function() return false end
            assert.same({}, Show("Class Rebuff", "CheckButton"))
        end)
    end)

    it("refuses to open in combat", function()
        addon.InitializeOptions()
        inCombat = true
        addon.OpenOptions("food")
        assert.same({}, opened)
        assert.same({ "Settings can't be opened in combat." }, addon.messages)
    end)

    it("opens the main page for an unknown key or none", function()
        addon.InitializeOptions()
        addon.OpenOptions("food")
        addon.OpenOptions("nosuchpage")
        addon.OpenOptions()
        assert.same({ "Food Reminder", "Espi Utils", "Espi Utils" }, opened)
    end)

    it("refreshes the rest of a page when one control fails", function()
        local errors = 0
        _G.geterrorhandler = function() return function() errors = errors + 1 end end
        addon.Food = FakeFood()
        addon.ready.food = true
        addon.InitializeOptions()
        local page = pages["Food Reminder"]
        page:Fire("OnShow")
        local ran = false
        page.refreshers[#page.refreshers + 1] = function() error("broke") end
        page.refreshers[#page.refreshers + 1] = function() ran = true end
        addon.RefreshOptions()
        assert.equal(1, errors)
        assert.is_true(ran)
    end)

    it("moves a dragged Bag Rules group to the side it is dropped on", function()
        local moves, cursorY = {}, 0
        local order = { top = { 1, 2 }, bottom = {} }
        addon.Bags = {
            Sides = { "top", "bottom" },
            Sections = { { name = "Food" }, { name = "Gear" } },
            GetSettings = function() return { order = order } end,
            MoveSection = function(...) moves[#moves + 1] = { ... } end,
            Sort = function() end,
            Preview = function() end,
            ResetDefaults = function() end,
        }
        addon.ready.bags = true
        _G.GetCursorPosition = function() return 100, cursorY end
        addon.InitializeOptions()
        pages["Bag Rules"]:Fire("OnShow")

        local rows = {}
        for _, w in ipairs(ui.created) do
            if w.section then rows[w.section] = w end
        end
        local list = rows[1]:GetParent()
        local scroll = list:GetParent():GetParent()
        list.top, list.bottom, list.left, list.right = 500, 0, 0, 330
        scroll.top, scroll.bottom = 600, -100

        cursorY = 390 -- 110 below the list's top, on the empty bottom side
        rows[1]:Fire("OnDragStart")
        rows[1]:Fire("OnDragStop")
        assert.same({ { 1, "bottom", 1 } }, moves)
    end)

    it("redraws the Bag Rules list after each drag between Top and Bottom", function()
        local order, cursorY = { top = { 1, 2 }, bottom = {} }, 0
        addon.Bags = {
            Sides = { "top", "bottom" },
            Sections = { { name = "Food" }, { name = "Gear" } },
            GetSettings = function() return { order = order } end,
            MoveSection = function(section, side, index)
                for _, list in pairs(order) do
                    for i = #list, 1, -1 do
                        if list[i] == section then table.remove(list, i) end
                    end
                end
                table.insert(order[side], index, section)
            end,
        }
        addon.ready.bags = true
        _G.GetCursorPosition = function() return 100, cursorY end
        addon.InitializeOptions()
        pages["Bag Rules"]:Fire("OnShow")

        local rows = {}
        for _, w in ipairs(ui.created) do
            if w.section then rows[w.section] = w end
        end
        local list = rows[1]:GetParent()
        local scroll = list:GetParent():GetParent()
        list.top, list.bottom, list.left, list.right = 500, 0, 0, 330
        scroll.top, scroll.bottom = 600, -100
        local empty = ui.Find({ text = "Drop a group here" })
        local function Drag(section, offset)
            cursorY = list.top - offset
            rows[section]:Fire("OnDragStart")
            assert.is_function(list.scripts.OnUpdate)
            rows[section]:Fire("OnDragStop")
            assert.is_nil(list.scripts.OnUpdate)
        end
        local function Offsets() return { -rows[1].points[1][3], -rows[2].points[1][3] } end

        assert.same({ 24, 47 }, Offsets())
        assert.is_false(empty[1]:IsShown())
        assert.is_true(empty[2]:IsShown())

        Drag(1, 110)
        assert.same({ top = { 2 }, bottom = { 1 } }, order)
        assert.same({ 76, 24 }, Offsets())
        assert.is_false(empty[2]:IsShown())

        Drag(1, 26)
        assert.same({ top = { 1, 2 }, bottom = {} }, order)
        assert.same({ 24, 47 }, Offsets())
        assert.is_true(empty[2]:IsShown())

        Drag(1, 550) -- below the list: not a drop
        assert.same({ top = { 1, 2 }, bottom = {} }, order)
    end)

    it("turns a Bag Rules group on and off with the checkbox on its row", function()
        local db = { order = { top = { 1, 2 }, bottom = {} }, junk = true }
        addon.Bags = {
            Sides = { "top", "bottom" },
            Sections = { { name = "Junk", setting = "junk" }, { name = "Other" } },
            GetSettings = function() return db end,
            Set = function(key, on) db[key] = on and true or false end,
        }
        addon.ready.bags = true
        addon.InitializeOptions()
        pages["Bag Rules"]:Fire("OnShow")
        local rows = {}
        for _, w in ipairs(ui.created) do
            if w.section then rows[w.section] = w end
        end
        assert.is_nil(rows[2].check)
        local check = rows[1].check
        assert.is_true(check:GetChecked())
        check:SetChecked(false)
        check:Fire("OnClick")
        assert.is_false(db.junk)
        db.junk = true
        addon.RefreshOptions()
        assert.is_true(check:GetChecked())
    end)

    describe("Mouseover Macros", function()
        local spells

        before_each(function()
            _G.strtrim = helpers.Strtrim
            _G.ChatFrameUtil = { InsertLink = function() return false end }
            _G.ChatEdit_InsertLink = nil
            _G.hooksecurefunc = helpers.HookSecureFunc
            spells = {}
            local function Find(name)
                for i, e in ipairs(spells) do
                    if e.name == name then return i end
                end
            end
            addon.Mouseover = {
                LABEL = { help = "friendly", harm = "hostile" },
                GetList = function() return spells end,
                GetSpellbook = function()
                    return { { name = "Heal", lower = "heal" }, { name = "Smite", lower = "smite" } }
                end,
                Has = function(name) return Find(name) ~= nil end,
                Add = function(cmd, name)
                    if name == "Nonsense" then return false end
                    spells[#spells + 1] = { name = name, kind = cmd == "harm" and "harm" or "help" }
                    return true
                end,
                SetKind = function(name, kind) spells[Find(name)].kind = kind end,
                Remove = function(name) table.remove(spells, Find(name)) end,
            }
            addon.ready.mouseover = true
            addon.InitializeOptions()
            pages["Mouseover Macros"]:Fire("OnShow")
        end)

        local function Click(text, n) ui.Find({ kind = "Button", text = text })[n or 1]:Fire("OnClick") end

        -- "<kind button> <spell>" for each shown row of the list.
        local function Rows()
            local shown = {}
            for _, remove in ipairs(ui.Find({ kind = "Button", text = "X" })) do
                local row = remove:GetParent()
                if row:IsShown() then shown[#shown + 1] = row.kind:GetText() .. " " .. row.label:GetText() end
            end
            return shown
        end

        it("puts a spell shift-clicked in the spellbook into the focused box", function()
            local box = ui.Find({ kind = "EditBox" })[1]
            local function Insert(link) _G.ChatFrameUtil.InsertLink(link) end
            local heal = "|cff71d5ff|Hspell:2050:0|h[Heal]|h|r"
            Insert(heal)
            assert.equal("", box:GetText()) -- no focus: the link was meant for the chat
            box:SetFocus()
            Insert(heal)
            assert.equal("Heal", box:GetText())
            Insert("|cff71d5ff|Hspell:585:0|h[Smite]|h|r")
            assert.equal("Heal, Smite", box:GetText())
            Insert("|cffffffff|Hitem:117::|h[Tough Jerky]|h|r")
            assert.equal("Heal, Smite", box:GetText())
            box:SetText("Heal, ")
            Insert(heal)
            assert.equal("Heal, Heal", box:GetText())
        end)

        it("takes shift-clicked spells on a client with only the old link function", function()
            local hooks = {}
            _G.ChatFrameUtil = nil
            _G.ChatEdit_InsertLink = function() return false end
            _G.hooksecurefunc = function(name, hook) hooks[name] = hook end
            addon.InitializeOptions()
            pages["Mouseover Macros"]:Fire("OnShow")
            local boxes = ui.Find({ kind = "EditBox" })
            local box = boxes[#boxes]
            box:SetFocus()
            hooks.ChatEdit_InsertLink("|cff71d5ff|Hspell:2050:0|h[Heal]|h|r")
            assert.equal("Heal", box:GetText())
        end)

        it("adds, switches and removes spells", function()
            local box = ui.Find({ kind = "EditBox" })[1]
            local empty = ui.Find({ text = "No spells yet. Add one above." })[1]
            assert.is_true(empty:IsShown())

            box:SetText(" Heal ")
            box:Fire("OnEnterPressed")
            box:SetText("Smite")
            Click("Add hostile")
            assert.same({ "Friendly Heal", "Hostile Smite" }, Rows())
            assert.equal("", box:GetText())
            assert.is_false(empty:IsShown())

            box:SetText("Nonsense")
            Click("Add friendly")
            assert.equal("Nonsense", box:GetText()) -- kept to correct

            local remove = ui.Find({ kind = "Button", text = "X" })
            remove[1]:GetParent().kind:Fire("OnClick")
            assert.same({ "Hostile Heal", "Hostile Smite" }, Rows())
            remove[1]:GetParent().kind:Fire("OnClick")
            assert.same({ "Friendly Heal", "Hostile Smite" }, Rows())

            remove[1]:Fire("OnClick")
            assert.same({ "Hostile Smite" }, Rows())
            remove[1]:Fire("OnClick")
            assert.same({}, Rows())
            assert.is_true(empty:IsShown())
        end)

        it("adds spells from the picker and closes it with the page", function()
            _G.UISpecialFrames = {}
            Click("Pick spells")
            local picker = ui.Find({ template = "BasicFrameTemplateWithInset" })[1]
            assert.is_true(picker:IsShown())
            assert.same({ "EspiUtilsSpellPicker" }, _G.UISpecialFrames)

            ui.Find({ kind = "Button", text = "Hostile" })[2]:Fire("OnClick")
            assert.same({ "Hostile Smite" }, Rows())

            local search = ui.Find({ kind = "EditBox", parent = picker })[1]
            search:SetText("HEA")
            search:Fire("OnTextChanged")
            ui.Find({ kind = "Button", text = "Friendly" })[1]:Fire("OnClick")
            assert.same({ "Hostile Smite", "Friendly Heal" }, Rows())

            -- The page's content, not the page, carries the hook.
            ui.Find({ kind = "Button", text = "Pick spells" })[1]:GetParent():Fire("OnHide")
            assert.is_false(picker:IsShown())
        end)
    end)
end)

-- The real modules, dispatcher and settings pages together, with none of the modules' game functions.
describe("modules on a client without their functions", function()
    local restore, addon, ui, registered

    local LACKS = "this client lacks the game functions "
    local MODULES = {
        { key = "food", page = "Food Reminder", title = "The food reminder is", needs = "it needs.",
            commands = { "food", "food on", "food status", "food test" } },
        { key = "rebuff", page = "Class Rebuff", title = "Rebuff reminders are", needs = "they need.",
            commands = { "rebuff", "rebuff on", "rebuff status", "rebuff test" } },
        { key = "quests", page = "Quest Tracker", title = "Quest sort is", needs = "it needs.",
            commands = { "quests", "quests on", "quests sort", "quests keepeasy", "quests status" } },
        { key = "materials", page = "Raw Materials", title = "Materials are", needs = "they need.",
            commands = { "mats", "mats on", "mats list", "mats status", "mats copy" } },
        { key = "mouseover", page = "Mouseover Macros", title = "Mouseover Macros is", needs = "it needs.",
            commands = { "mouseover", "mouseover add Renew", "mo sync" } },
        { key = "thanks", page = "Buff Thanks", title = "Buff Thanks are", needs = "they need.",
            commands = { "thanks", "thanks on", "thank status" } },
    }

    before_each(function()
        restore = helpers.SaveGlobals({ "CreateFrame", "Settings", "geterrorhandler", "Enum", "SlashCmdList",
            "strtrim", "CopyTable", "EspiUtilsDB", "EspiUtilsAccountDB", "SLASH_ESPIUTILS1", "SLASH_ESPIUTILS2",
            "SLASH_ESPIUTILS_BAGS1", "SLASH_ESPIUTILS_BAGS2", "SLASH_ESPIUTILS_MO1", "SLASH_ESPIUTILS_MO2",
            "EspiUtils_OnCompartmentClick", "EspiUtils_OnCompartmentEnter", "EspiUtils_OnCompartmentLeave",
            "C_Spell", "C_UnitAuras", "C_QuestLog", "C_PlayerInfo", "C_TradeSkillUI", "GetNumMacros" })
        for _, name in ipairs({ "Settings", "EspiUtilsDB", "EspiUtilsAccountDB", "C_Spell", "C_UnitAuras",
            "C_QuestLog", "C_PlayerInfo", "C_TradeSkillUI", "GetNumMacros" }) do
            _G[name] = nil
        end
        _G.geterrorhandler = function() return error end
        _G.Enum, _G.SlashCmdList, _G.strtrim = {}, {}, helpers.Strtrim
        _G.CopyTable = helpers.CopyTable
        ui = PageUI()
        -- ui frames plus the event methods; registered lists what was listened for.
        registered = {}
        _G.CreateFrame = function(...)
            local frame = ui.CreateFrame(...)
            function frame:RegisterEvent(event) registered[#registered + 1] = event end
            frame.RegisterUnitEvent = frame.RegisterEvent
            function frame:UnregisterEvent() end
            return frame
        end

        local visibility = {} -- what the reminders gave the banner
        local function Nothing() end
        addon = helpers.FakeAddon({
            PlayerClass = "PRIEST",
            Banner = { Init = Nothing, OnVisibilityChanged = function(fn) visibility[#visibility + 1] = fn end },
            InitializeTimedReminders = Nothing, InitializeCustomReminders = Nothing, InitBagRules = Nothing,
            InitializeBewsh = Nothing, InitMinimapButton = Nothing, BuildBagsPage = Nothing,
        })
        assert(loadfile("Reminder.lua"))("EspiUtils", addon)
        for _, file in ipairs({ "Food.lua", "ClassBuffs.lua", "QuestSort.lua" }) do
            assert(loadfile(file))("EspiUtils", addon)
        end
        helpers.LoadMaterials(addon)
        assert(loadfile("Thanks.lua"))("EspiUtils", addon)
        assert(loadfile("MouseoverMacros.lua"))("EspiUtils", addon)
        LoadOptions(addon)
        assert(loadfile("EspiUtils.lua"))("EspiUtils", addon)
        local loader = ui.created[#ui.created]
        loader:Fire("OnEvent", "ADDON_LOADED", "EspiUtils")
        for _, fn in ipairs(visibility) do fn("PLAYER_ENTERING_WORLD", true) end
    end)
    after_each(function() restore() end)

    it("prints nothing at login and listens for no game events", function()
        assert.same({}, addon.messages)
        assert.same({ "ADDON_LOADED" }, registered)
        assert.is_true(addon.ready.options)
    end)

    for _, module in ipairs(MODULES) do
        it("gives one message for every command and on the page: " .. module.key, function()
            for _, command in ipairs(module.commands) do
                addon.messages[1] = nil
                _G.SlashCmdList.ESPIUTILS(command)
                assert.same({ module.title .. " off: " .. LACKS .. module.needs }, addon.messages, command)
            end
            local before = #ui.created
            ui.Find({ name = module.page })[1]:Fire("OnShow")
            local texts = {}
            for i = before + 1, #ui.created do
                if ui.created[i].kind == "FontString" then texts[#texts + 1] = ui.created[i].text end
            end
            assert.same({ module.page, "|cffff6060Off:|r " .. LACKS .. module.needs }, texts)
        end)
    end
end)

describe("a settings file that failed to load", function()
    local restore, addon, ui

    before_each(function()
        restore = helpers.SaveGlobals({ "CreateFrame", "Settings", "geterrorhandler" })
        _G.geterrorhandler = function() return error end
        ui = PageUI()
        _G.CreateFrame = ui.CreateFrame
        _G.Settings = nil
        addon = helpers.FakeAddon({
            ready = { options = true },
            ModuleOffText = function(key) return key .. " didn't start" end,
        })
    end)
    after_each(function() restore() end)

    it("fails the settings window's own init, not the load, without OptionsKit.lua", function()
        assert(loadfile("Options.lua"))("EspiUtils", addon)
        assert.has_error(addon.InitializeOptions, "OptionsKit.lua didn't load")
        addon.RefreshOptions() -- every command ends with this
    end)

    it("keeps the other pages without the Bag Rules and Mouseover Macros files", function()
        assert(loadfile("OptionsKit.lua"))("EspiUtils", addon)
        assert(loadfile("Options.lua"))("EspiUtils", addon)
        addon.InitializeOptions()
        ui.Find({ name = "Food Reminder" })[1]:Fire("OnShow")
        assert.equal(1, #ui.Find({ text = "|cffff6060Off:|r food didn't start" }))
    end)
end)

describe("BagDropPosition", function()
    local restore, addon
    local sides = { "top", "bottom" }
    -- Rows of 20 under a header of 24, with 6 between the groups.
    local sizes = { row = 20, header = 24, gap = 6 }

    before_each(function()
        restore = helpers.SaveGlobals({ "CreateFrame" })
        _G.CreateFrame = helpers.FakeUI().CreateFrame
        addon = helpers.FakeAddon()
        assert(loadfile("BagPlan.lua"))("EspiUtils", addon)
    end)
    after_each(function() restore() end)

    local function Drop(offset, dragged, order, groups)
        return { addon.BagPlan.BagDropPosition(offset, dragged, sides, order, groups, sizes) }
    end

    it("takes a drop on an empty side", function()
        -- top: header, rows 1 and 2. bottom: header and the empty row.
        local order = { top = { 1, 2 }, bottom = {} }
        local groups = { top = { start = 0, finish = 64 }, bottom = { start = 70, finish = 114 } }
        assert.same({ "bottom", 1, 94 }, Drop(72, 1, order, groups))
        assert.same({ "bottom", 1, 94 }, Drop(500, 1, order, groups))

        order = { top = {}, bottom = { 1, 2 } }
        groups = { top = { start = 0, finish = 44 }, bottom = { start = 50, finish = 114 } }
        assert.same({ "top", 1, 24 }, Drop(10, 1, order, groups))
    end)

    it("gives the gap between groups to the end of the group above", function()
        local order = { top = { 1, 2 }, bottom = { 3 } }
        local groups = { top = { start = 0, finish = 64 }, bottom = { start = 70, finish = 114 } }
        assert.same({ "top", 3, 64 }, Drop(67, 3, order, groups))
        assert.same({ "top", 3, 64 }, Drop(70, 3, order, groups))
        assert.same({ "bottom", 1, 94 }, Drop(71, 2, order, groups))
    end)

    it("leaves the dragged section out of the index when dropping below itself", function()
        -- Rows at 24, 44 and 64; section 1 is dragged.
        local order = { top = { 1, 2, 3 }, bottom = {} }
        local groups = { top = { start = 0, finish = 84 }, bottom = { start = 90, finish = 134 } }
        assert.same({ "top", 1, 44 }, Drop(46, 1, order, groups)) -- where it already is
        assert.same({ "top", 2, 64 }, Drop(58, 1, order, groups))
        assert.same({ "top", 3, 84 }, Drop(80, 1, order, groups))
    end)
end)
