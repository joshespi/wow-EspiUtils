-- KeepBagsOpen.lua tells your closes from the game's by the order its hooks run in, so the
-- fakes here run them as the game does: a hook runs after the original, in the order added.
local helpers = require "helpers"

local GLOBALS = {
    "BACKPACK_CONTAINER", "C_ActionBar", "C_Container", "C_Timer", "CloseAllBags", "CloseWindows",
    "ContainerFrame_AllowedToOpenBags", "ContainerFrameCombinedBags", "ContainerFrameContainer",
    "CreateFrame", "Enum", "GetTime", "GetUIPanel", "HideUIPanel", "InCombatLockdown", "IsBagOpen",
    "KEYRING_CONTAINER", "NUM_CONTAINER_FRAMES", "OpenAllBags", "OpenBackpack", "OpenBag",
    "StaticPopup_Hide", "ToggleAllBags", "ToggleBackpack", "ToggleBag", "ToggleGameMenu",
    "UIParent", "UISpecialFrames", "TestSpecialFrame", "date", "geterrorhandler",
    "hooksecurefunc", "strtrim", "tContains", "wipe",
}

local BAGS = { 0, 1, 2 } -- the bags that have slots unless a test adds more
local REAGENT = 5
local FORBIDDEN = "ADDON_ACTION_FORBIDDEN"

local function NewFrame()
    local f = { shown = false, scripts = {} }
    function f:SetScript(event, fn) self.scripts[event] = { fn } end
    function f:HookScript(event, fn)
        self.scripts[event] = self.scripts[event] or {}
        table.insert(self.scripts[event], fn)
    end
    function f:Fire(event, ...)
        for _, fn in ipairs(self.scripts[event] or {}) do fn(self, ...) end
    end
    function f:IsShown() return self.shown end
    function f:Show()
        if self.shown then return end
        self.shown = true
        self:Fire("OnShow")
    end
    function f:Hide()
        if not self.shown then return end
        self.shown = false
        self:Fire("OnHide")
    end
    function f.GetName() return nil end
    function f.RegisterEvent() end
    function f.UnregisterEvent() end
    return f
end

describe("KeepBagsOpen", function()
    local restore, addon, db, timer, events, frames
    local slots, combat, allowed, clock, opened, hiddenPopups, panels, retries

    local function FrameOf(id)
        for _, f in ipairs(frames) do
            if f.shown and f.id == id then return f end
        end
    end

    local function OpenBags()
        local ids = {}
        for id = 0, REAGENT do
            if FrameOf(id) then ids[#ids + 1] = id end
        end
        return ids
    end

    local function StubGame()
        _G.BACKPACK_CONTAINER = 0
        _G.Enum = { BagIndex = { ReagentBag = REAGENT } }
        _G.C_Container = { GetContainerNumSlots = function(id) return slots[id] or 0 end }
        _G.KEYRING_CONTAINER, _G.C_ActionBar, _G.NUM_CONTAINER_FRAMES = nil, nil, nil
        _G.ContainerFrameCombinedBags = nil
        _G.CreateFrame = NewFrame
        _G.InCombatLockdown = function() return combat end
        _G.ContainerFrame_AllowedToOpenBags = function() return allowed end
        _G.GetTime = function() return clock end
        _G.date = function() return "2026-01-01 00:00:00" end
        _G.geterrorhandler = function() return error end
        _G.strtrim = helpers.Strtrim
        _G.wipe = helpers.Wipe
        _G.tContains = helpers.Contains
        _G.StaticPopup_Hide = function(which) hiddenPopups[#hiddenPopups + 1] = which end
        _G.hooksecurefunc = function(name, hook) helpers.HookSecureFunc(_G, name, hook) end

        timer = helpers.FakeTimer()
        _G.C_Timer = { After = function(delay, fn)
            if delay == 0.5 then retries = retries + 1 end
            timer.C_Timer.After(delay, fn)
        end }

        _G.ContainerFrameContainer = { ContainerFrames = {} }
        for i = 1, REAGENT + 1 do
            local f = NewFrame()
            f.CloseButton = NewFrame()
            -- Blizzard's own click handler closes the bag; ours is hooked after it.
            f.CloseButton:SetScript("OnClick", function() f:Hide() end)
            frames[i] = f
            _G.ContainerFrameContainer.ContainerFrames[i] = f
        end

        _G.IsBagOpen = function(id) return FrameOf(id) ~= nil end
        _G.OpenBag = function(id)
            if not allowed or FrameOf(id) then return end
            for _, f in ipairs(frames) do
                if not f.shown then
                    opened[#opened + 1] = id
                    f.id = id
                    f:Show()
                    return
                end
            end
        end
        _G.CloseAllBags = function()
            for _, f in ipairs(frames) do f:Hide() end
        end
        _G.ToggleBag = function(id)
            if FrameOf(id) then FrameOf(id):Hide() else _G.OpenBag(id) end
        end
        _G.ToggleBackpack = function() _G.ToggleBag(0) end
        _G.ToggleAllBags = function()
            if #OpenBags() > 0 then
                _G.CloseAllBags()
                return
            end
            for id = 0, REAGENT do
                if slots[id] then _G.OpenBag(id) end
            end
        end
        -- The game's own openers go through the toggles.
        _G.OpenBackpack = function()
            if not FrameOf(0) then _G.ToggleBackpack() end
        end
        _G.OpenAllBags = function()
            if #OpenBags() == 0 then _G.ToggleAllBags() end
        end

        _G.UIParent = NewFrame()
        _G.UIParent.shown = true
        _G.GetUIPanel = function(key) return panels[key] end
        _G.UISpecialFrames = { "TestSpecialFrame" }
        _G.TestSpecialFrame = NewFrame()
        _G.HideUIPanel = function(f) f:Hide() end
        _G.CloseWindows = function()
            for _, f in pairs(panels) do _G.HideUIPanel(f) end
            _G.TestSpecialFrame:Hide()
        end
        -- Escape: bags close first, then the other windows. Our hook runs after both.
        _G.ToggleGameMenu = function()
            _G.CloseAllBags()
            _G.CloseWindows()
        end
    end

    local function Load(settings)
        addon = helpers.FakeAddon()
        local made = {}
        _G.CreateFrame = function()
            made[#made + 1] = NewFrame()
            return made[#made]
        end
        assert(loadfile("KeepBagsOpen.lua"))("EspiUtils", addon)
        events = made[1]
        db = settings or {}
        addon.InitKeepBagsOpen(db)
    end

    local function Event(name, ...)
        events:Fire("OnEvent", name, ...)
    end

    -- The player opens every bag with slots, and the next frame records it.
    local function OpenByPlayer()
        _G.ToggleAllBags()
        timer.Flush()
        opened = {}
    end

    local function ShowPanel()
        local panel = NewFrame()
        panel:Show()
        panels.left = panel
        return panel
    end

    -- Something closes the bags and Reconcile reopens them, so a reopen is on record.
    local function ReopenOnce()
        OpenByPlayer()
        _G.CloseAllBags()
        timer.Flush()
        assert.are.same(BAGS, opened)
    end

    before_each(function()
        restore = helpers.SaveGlobals(GLOBALS)
        slots = { [0] = 16, [1] = 16, [2] = 16 }
        combat, allowed, clock, retries = false, true, 100, 0
        opened, hiddenPopups, panels, frames = {}, {}, {}, {}
        StubGame()
        Load()
    end)

    after_each(function() restore() end)

    describe("who closed the bags", function()
        it("saves a close from the bag key", function()
            OpenByPlayer()
            assert.are.same(BAGS, db.want)
            _G.ToggleAllBags()
            timer.Flush()
            assert.are.same({}, db.want)
            assert.are.same({}, OpenBags())
        end)

        it("saves a close from a bag's X button", function()
            OpenByPlayer()
            FrameOf(1).CloseButton:Fire("OnClick")
            timer.Flush()
            assert.are.same({ 0, 2 }, db.want)
            assert.are.same({ 0, 2 }, OpenBags())
        end)

        it("undoes a close by the game on the next frame", function()
            OpenByPlayer()
            _G.CloseAllBags()
            assert.are.same({}, OpenBags())
            timer.Flush()
            assert.are.same(BAGS, OpenBags())
            assert.are.same(BAGS, db.want)
        end)

        it("does not record a toggle made inside the game's OpenBackpack", function()
            OpenByPlayer()
            _G.CloseAllBags()
            _G.OpenBackpack()
            timer.Flush()
            assert.are.same(BAGS, db.want)
            assert.are.same(BAGS, OpenBags())
        end)

        it("does not record a toggle made inside the game's OpenAllBags", function()
            db.want = { 0 }
            _G.OpenAllBags()
            timer.Flush()
            assert.are.same({ 0 }, db.want)
        end)
    end)

    describe("Escape", function()
        it("puts bags back at once when it also closed a panel", function()
            OpenByPlayer()
            local panel = ShowPanel()
            _G.ToggleGameMenu()
            assert.is_false(panel:IsShown())
            assert.are.same(BAGS, OpenBags()) -- before any timer runs
            timer.Flush()
            assert.are.same(BAGS, db.want)
        end)

        it("counts a UISpecialFrames window as another window", function()
            OpenByPlayer()
            _G.TestSpecialFrame:Show()
            _G.ToggleGameMenu()
            assert.are.same(BAGS, OpenBags())
            assert.are.same(BAGS, db.want)
        end)

        it("is your close when bags were all it closed", function()
            OpenByPlayer()
            _G.ToggleGameMenu()
            assert.are.same({}, db.want)
            timer.Flush()
            assert.are.same({}, OpenBags())
        end)

        it("is your close when the other window stayed open", function()
            OpenByPlayer()
            local panel = ShowPanel()
            _G.CloseWindows = function() end
            _G.ToggleGameMenu()
            assert.is_true(panel:IsShown())
            assert.are.same({}, db.want)
            assert.are.same({}, OpenBags())
        end)

        it("changes nothing when no bags were open", function()
            db.want = { 0 }
            _G.ToggleGameMenu()
            assert.are.same({ 0 }, db.want)
            assert.are.same({}, opened)
        end)
    end)

    describe("combat", function()
        it("leaves closed bags until combat ends", function()
            OpenByPlayer()
            combat = true
            _G.CloseAllBags()
            timer.Flush()
            Event("BAG_UPDATE_DELAYED")
            assert.are.same({}, opened)
            combat = false
            Event("PLAYER_REGEN_ENABLED")
            assert.are.same(BAGS, opened)
        end)

        it("still wants the waiting bags after a toggle during combat", function()
            OpenByPlayer()
            combat = true
            _G.CloseAllBags()
            timer.Flush()
            _G.ToggleBag(1)
            timer.Flush()
            assert.are.same({ 1, 0, 2 }, db.want)
            opened = {}
            combat = false
            Event("PLAYER_REGEN_ENABLED")
            assert.are.same({ 0, 2 }, opened)
        end)
    end)

    describe("while bags are not allowed", function()
        local function Block()
            OpenByPlayer()
            allowed = false
            _G.CloseAllBags()
            timer.Flush()
        end

        it("polls 10 times and then stops", function()
            Block()
            assert.are.equal(10, retries)
            Event("BAG_UPDATE_DELAYED")
            timer.Flush()
            assert.are.equal(10, retries)
            assert.are.same({}, opened)
        end)

        it("does not save a toggle that did nothing", function()
            Block()
            _G.ToggleAllBags()
            timer.Flush()
            assert.are.same(BAGS, db.want)
        end)

        it("reopens when a panel hides, and gets 10 new polls after that", function()
            Block()
            allowed = true
            _G.HideUIPanel(ShowPanel())
            timer.Flush()
            assert.are.same(BAGS, opened)
            retries = 0
            allowed = false
            _G.CloseAllBags()
            timer.Flush()
            assert.are.equal(10, retries)
        end)

        it("reopens when the UI is shown again", function()
            Block()
            allowed = true
            _G.UIParent:Hide()
            _G.UIParent:Show()
            timer.Flush()
            assert.are.same(BAGS, opened)
        end)
    end)

    describe("blocked actions", function()
        local function Block(func, event, owner)
            Event(event or FORBIDDEN, owner or "EspiUtils", func)
        end

        it("reports RunBinding() before any reopen and leaves the popup", function()
            Block("RunBinding()")
            timer.Flush()
            assert.are.equal(1, #addon.messages)
            assert.is_truthy(addon.messages[1]:find("the game blocked RunBinding()", 1, true))
            assert.are.same({}, hiddenPopups)
        end)

        it("keeps RunBinding() quiet after a reopen, but saves it", function()
            ReopenOnce()
            clock = 102
            Block("RunBinding()")
            timer.Flush()
            assert.are.same({}, addon.messages)
            assert.are.same({ FORBIDDEN }, hiddenPopups)
            assert.are.equal("RunBinding()", db.blocked[1].func)
            assert.are.equal("0,1,2", db.blocked[1].lastOpened)
            assert.are.equal(2, db.blocked[1].lastOpenedAgo)
        end)

        it("is loud for another function after a reopen", function()
            ReopenOnce()
            Block("UseContainerItem()")
            timer.Flush()
            assert.are.equal(1, #addon.messages)
            assert.are.same({}, hiddenPopups)
        end)

        it("is loud for ADDON_ACTION_BLOCKED after a reopen", function()
            ReopenOnce()
            Block("RunBinding()", "ADDON_ACTION_BLOCKED")
            timer.Flush()
            assert.are.equal(1, #addon.messages)
            assert.are.same({}, hiddenPopups)
        end)

        it("is loud when turned off", function()
            ReopenOnce()
            addon.Keep.SetEnabled(false)
            Block("RunBinding()")
            timer.Flush()
            assert.are.equal(1, #addon.messages)
            assert.are.same({}, hiddenPopups)
        end)

        it("leaves another addon's popup that replaced ours", function()
            ReopenOnce()
            Block("RunBinding()")
            Block("Foo()", FORBIDDEN, "OtherAddon")
            timer.Flush()
            assert.are.same({}, hiddenPopups)
            assert.are.equal(1, #db.blocked)
        end)

        it("keeps the newest 10", function()
            for i = 1, 11 do Block("F" .. i) end
            assert.are.equal(10, #db.blocked)
            assert.are.equal("F11", db.blocked[1].func)
            assert.are.equal("F2", db.blocked[10].func)
        end)

        it("counts repeats in one entry, moved to the front", function()
            Block("A")
            Block("B")
            Block("A")
            Block("A")
            assert.are.equal(2, #db.blocked)
            assert.are.equal("A", db.blocked[1].func)
            assert.are.equal(3, db.blocked[1].count)
            assert.are.equal(1, db.blocked[2].count)
            assert.are.equal(2, #addon.messages) -- one chat line per function
        end)

        it("counts each event of a function apart", function()
            Block("A")
            Block("A", "ADDON_ACTION_BLOCKED")
            assert.are.equal(2, #db.blocked)
            assert.are.equal(1, db.blocked[1].count)
        end)
    end)

    describe("SetEnabled", function()
        it("does nothing to closes while off", function()
            OpenByPlayer()
            addon.Keep.SetEnabled(false)
            _G.CloseAllBags()
            timer.Flush()
            _G.ToggleBag(1)
            timer.Flush()
            assert.are.same(BAGS, db.want)
            assert.are.same({ 1 }, OpenBags())
        end)

        it("wants what is open when turned on", function()
            addon.Keep.SetEnabled(false)
            db.want = { 2 }
            _G.OpenBag(0)
            addon.Keep.SetEnabled(true)
            assert.are.same({ 0 }, db.want)
        end)

        it("reopens the saved set when turned on with nothing open", function()
            addon.Keep.SetEnabled(false)
            db.want = { 0, 2 }
            addon.Keep.SetEnabled(true)
            assert.are.same({ 0, 2 }, opened)
        end)

        it("says so when there is nothing to keep", function()
            addon.HandleKeepBagsCommand("off")
            addon.messages = {}
            addon.HandleKeepBagsCommand("on")
            assert.are.same({ "on. No bags are open; open the ones you want kept." }, addon.messages)
        end)
    end)

    describe("SetReagent", function()
        before_each(function()
            slots[REAGENT] = 8
        end)

        it("stops wanting the reagent bag without closing it", function()
            OpenByPlayer()
            assert.are.same({ 0, 1, 2, REAGENT }, db.want)
            addon.Keep.SetReagent(false)
            assert.are.same(BAGS, db.want)
            assert.are.same({ 0, 1, 2, REAGENT }, OpenBags())
            _G.CloseAllBags()
            timer.Flush()
            assert.are.same(BAGS, opened)
        end)

        it("also drops a reagent bag waiting for combat to end", function()
            OpenByPlayer()
            combat = true
            _G.CloseAllBags()
            timer.Flush()
            addon.Keep.SetReagent(false)
            _G.ToggleBag(1)
            timer.Flush()
            assert.are.same({ 1, 0, 2 }, db.want)
        end)
    end)
end)
