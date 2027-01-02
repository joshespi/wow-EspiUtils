-- Unit specs for the shared helpers in Core.lua, run with: busted spec/core_spec.lua
-- Core's frames are captured so their events can be fired.

local helpers = require("helpers")

local GLOBALS = {
    "CreateFrame", "InCombatLockdown", "geterrorhandler", "C_AddOns", "IsAddOnLoaded",
    "GetAddOnInfo", "EventUtil", "C_TooltipInfo", "issecretvalue", "C_Container",
    "C_UnitAuras", "GameTooltip", "C_Item", "C_Spell",
    "ContainerFrame_GetContainerNumSlots", "GetContainerNumSlots",
}

describe("Core", function()
    local restore, addon, w, events

    before_each(function()
        restore = helpers.SaveGlobals(GLOBALS)
        w = { combat = false, errors = {}, loaded = {}, waiting = {} }
        _G.InCombatLockdown = function() return w.combat end
        _G.geterrorhandler = function()
            return function(err) w.errors[#w.errors + 1] = err end
        end
        _G.C_AddOns = {
            IsAddOnLoaded = function(name) return w.loaded[name] or false end,
            DoesAddOnExist = function(name) return name ~= "Blizzard_Gone" end,
        }
        _G.EventUtil = nil
        _G.C_TooltipInfo, _G.C_Container = nil, nil
        _G.ContainerFrame_GetContainerNumSlots, _G.GetContainerNumSlots = nil, nil
        _G.issecretvalue = function(value) return value == "secret" end
        events = helpers.FakeEvents()
        _G.CreateFrame = events.CreateFrame
        addon = helpers.FakeAddon()
    end)
    after_each(function() restore() end)

    local function Fire(...) events.Fire(...) end

    local function LeaveCombat()
        w.combat = false
        Fire("PLAYER_REGEN_ENABLED")
    end

    local function Load(name)
        w.loaded[name] = true
        Fire("ADDON_LOADED", name)
    end

    it("RegisterEvents skips an event the client doesn't have", function()
        events.unknown.GONE_EVENT = true
        local frame = _G.CreateFrame("Frame")
        addon.RegisterEvents(frame, { "FIRST_EVENT", "GONE_EVENT", "LAST_EVENT" })
        assert.is_true(frame.registered.FIRST_EVENT)
        assert.is_nil(frame.registered.GONE_EVENT)
        assert.is_true(frame.registered.LAST_EVENT)
    end)

    it("UnitKey gives a unit's GUID, and nil when it is missing, hidden or can't be asked for", function()
        local guids = { player = "Player-1-ME", target = "secret" }
        local saved = helpers.SaveGlobals({ "UnitGUID" })
        finally(saved)
        _G.UnitGUID = function(unit) return guids[unit] end
        assert.equal("Player-1-ME", addon.UnitKey("player"))
        assert.is_nil(addon.UnitKey("target"))
        assert.is_nil(addon.UnitKey("focus"))
        _G.UnitGUID = nil
        assert.is_nil(addon.UnitKey("player"))
    end)

    describe("tooltips", function()
        local tip, widget

        before_each(function()
            tip = { lines = {}, shown = false }
            _G.GameTooltip = {
                SetOwner = function(_, owner, anchor) tip.owner, tip.anchor = owner, anchor end,
                SetText = function(_, text) tip.title = text end,
                AddLine = function(_, ...) tip.lines[#tip.lines + 1] = { ... } end,
                Show = function() tip.shown = true end,
                Hide = function() tip.shown = false end,
            }
            widget = _G.CreateFrame("Frame")
        end)

        it("shows the title on hover and hides on leave", function()
            addon.SetTooltip(widget, "Title")
            widget.scripts.OnEnter(widget)
            assert.is_true(tip.shown)
            assert.equals("Title", tip.title)
            assert.equals(widget, tip.owner)
            assert.equals("ANCHOR_RIGHT", tip.anchor)
            widget.scripts.OnLeave(widget)
            assert.is_false(tip.shown)
        end)

        it("asks a function for the title and lines on each hover", function()
            local title = "First"
            addon.SetTooltip(widget, function() return title, "white", { "grey", 0.7, 0.6, 0.5 } end, "ANCHOR_LEFT")
            widget.scripts.OnEnter(widget)
            assert.equals("First", tip.title)
            assert.equals("ANCHOR_LEFT", tip.anchor)
            assert.same({ { "white", 1, 1, 1, true }, { "grey", 0.7, 0.6, 0.5, true } }, tip.lines)
            title = "Second"
            widget.scripts.OnEnter(widget)
            assert.equals("Second", tip.title)
        end)

        it("shows nothing when the function returns no title", function()
            addon.SetTooltip(widget, function() end)
            widget.scripts.OnEnter(widget)
            assert.is_false(tip.shown)
            assert.is_nil(tip.owner)
        end)
    end)

    describe("AfterCombat", function()
        it("runs at once out of combat", function()
            local runs = 0
            addon.AfterCombat("a", function() runs = runs + 1 end)
            assert.equals(1, runs)
        end)

        it("keeps the last function per key and runs it once", function()
            local ran = {}
            w.combat = true
            addon.AfterCombat("a", function() ran[#ran + 1] = "first" end)
            addon.AfterCombat("a", function() ran[#ran + 1] = "second" end)
            assert.same({}, ran)
            LeaveCombat()
            assert.same({ "second" }, ran)
            Fire("PLAYER_REGEN_ENABLED")
            assert.same({ "second" }, ran)
        end)

        it("runs every key", function()
            local ran = {}
            w.combat = true
            addon.AfterCombat("a", function() ran.a = true end)
            addon.AfterCombat("b", function() ran.b = true end)
            LeaveCombat()
            assert.same({ a = true, b = true }, ran)
        end)

        it("runs the other callbacks when one fails", function()
            local runs = 0
            w.combat = true
            -- All fail, so the result doesn't depend on the queue's order.
            for _, key in ipairs({ "a", "b", "c" }) do
                addon.AfterCombat(key, function()
                    runs = runs + 1
                    error("boom " .. key)
                end)
            end
            LeaveCombat()
            assert.equals(3, runs)
            assert.equals(3, #w.errors)
        end)
    end)

    describe("WhenFrame", function()
        local frame, found, got

        local function Get() return found end
        local function Use(f) got[#got + 1] = f end

        before_each(function()
            frame, found, got = {}, nil, {}
        end)

        local function UseEventUtil()
            _G.EventUtil = { ContinueOnAddOnLoaded = function(name, fn) w.waiting[name] = fn end }
        end

        it("runs at once when the frame exists", function()
            found = frame
            addon.WhenFrame(Get, "Blizzard_UI", Use)
            assert.equals(1, #got)
            assert.equals(frame, got[1])
        end)

        it("waits for the owner to load with ContinueOnAddOnLoaded", function()
            UseEventUtil()
            addon.WhenFrame(Get, "Blizzard_UI", Use)
            assert.equals(0, #got)
            found = frame
            w.waiting.Blizzard_UI()
            assert.equals(frame, got[1])
        end)

        it("waits for the owner's ADDON_LOADED without EventUtil", function()
            addon.WhenFrame(Get, "Blizzard_UI", Use)
            found = frame
            Load("Blizzard_Other")
            assert.equals(0, #got)
            Load("Blizzard_UI")
            assert.equals(1, #got)
            Load("Blizzard_UI")
            assert.equals(1, #got)
        end)

        it("reports a missing frame once", function()
            local reports = 0
            addon.WhenFrame(Get, "Blizzard_UI", Use, { missing = function() reports = reports + 1 end })
            assert.equals(0, reports)
            Load("Blizzard_UI")
            Load("Blizzard_UI")
            assert.equals(1, reports)
            assert.equals(0, #got)
        end)

        it("reports a missing frame with EventUtil too", function()
            UseEventUtil()
            local reports = 0
            addon.WhenFrame(Get, "Blizzard_UI", Use, { missing = function() reports = reports + 1 end })
            w.waiting.Blizzard_UI()
            assert.equals(1, reports)
        end)

        it("reports at once when the owner is already loaded", function()
            w.loaded.Blizzard_UI = true
            local reports = 0
            addon.WhenFrame(Get, "Blizzard_UI", Use, { missing = function() reports = reports + 1 end })
            assert.equals(1, reports)
        end)

        it("stays silent about a missing frame without opts.missing", function()
            w.loaded.Blizzard_UI = true
            addon.WhenFrame(Get, "Blizzard_UI", Use)
            assert.equals(0, #got)
            assert.same({}, addon.messages)
        end)

        it("does not wait for an addon this client doesn't have, or for none", function()
            local reports = {}
            addon.WhenFrame(Get, "Blizzard_Gone", Use, { missing = function() reports[#reports + 1] = "gone" end })
            addon.WhenFrame(Get, nil, Use, { missing = function() reports[#reports + 1] = "none" end })
            assert.same({ "gone", "none" }, reports)
        end)

        it("with opts.combat waits for combat to end", function()
            found, w.combat = frame, true
            addon.WhenFrame(Get, nil, Use, { combat = true })
            assert.equals(0, #got)
            LeaveCombat()
            assert.equals(1, #got)
        end)

        it("with opts.combat waits when the owner loads during combat", function()
            addon.WhenFrame(Get, "Blizzard_UI", Use, { combat = true })
            found, w.combat = frame, true
            Load("Blizzard_UI")
            assert.equals(0, #got)
            LeaveCombat()
            assert.equals(1, #got)
        end)

        it("without opts.combat runs during combat", function()
            found, w.combat = frame, true
            addon.WhenFrame(Get, nil, Use)
            assert.equals(1, #got)
        end)
    end)

    describe("BagTooltipMatches", function()
        local data, seen

        before_each(function()
            data, seen = nil, {}
            _G.C_TooltipInfo = { GetBagItem = function(bag, slot)
                if bag == 1 and slot == 2 then return data end
            end }
        end)

        local function Matches(wanted)
            return addon.BagTooltipMatches(1, 2, function(text)
                seen[#seen + 1] = text
                return text == wanted
            end)
        end

        local function Lines(...)
            local lines = {}
            for _, text in ipairs({ ... }) do lines[#lines + 1] = { leftText = text } end
            data = { lines = lines }
        end

        it("tells a match from no match", function()
            Lines("Bread", "Conjured Item")
            assert.is_true(Matches("Conjured Item"))
            assert.is_false(Matches("Soulbound"))
        end)

        it("returns nil while the item has not loaded", function()
            for _, unloaded in ipairs({ false, {}, { lines = {} } }) do
                data = unloaded or nil
                local matched, noApi = Matches("Bread")
                assert.is_nil(matched)
                assert.is_nil(noApi)
            end
        end)

        it("returns nil, true without the tooltip API", function()
            for _, api in ipairs({ false, {} }) do
                _G.C_TooltipInfo = api or nil
                local matched, noApi = Matches("Bread")
                assert.is_nil(matched)
                assert.is_true(noApi)
            end
        end)

        it("skips lines without text", function()
            data = { lines = { {}, { leftText = "Bread" } } }
            assert.is_false(Matches("Soulbound"))
            assert.same({ "Bread" }, seen)
        end)

        it("isn't sure without a match when a line is secret", function()
            data = { lines = { { leftText = "secret" }, { leftText = "Bread" } } }
            assert.is_nil((Matches("secret")))
            assert.same({ "Bread" }, seen)
            assert.is_true(Matches("Bread"))
        end)

        it("isn't sure while the client is still retrieving the item", function()
            _G.RETRIEVING_ITEM_INFO = "Retrieving item information"
            Lines("Retrieving item information")
            assert.is_nil((Matches("Bread")))
        end)

        it("ItemTooltipTest reads each item once, except while unsure", function()
            local reads = 0
            local get = _G.C_TooltipInfo.GetBagItem
            _G.C_TooltipInfo.GetBagItem = function(...) reads = reads + 1 return get(...) end
            local test = addon.ItemTooltipTest(function(text) return text == "Bread" end, "no API")
            assert.is_nil(test(1, 2, 10))
            Lines("Bread")
            assert.is_true(test(1, 2, 10))
            assert.is_true(test(1, 2, 10))
            assert.equals(2, reads)
            Lines("Rock")
            assert.is_false(test(1, 2, 11))
            assert.is_false(test(1, 2, 11))
            assert.equals(3, reads)
            _G.C_TooltipInfo = nil
            assert.equals("no API", test(1, 2, 12))
        end)

        it("ItemTooltipTest isn't sure of no match until the item and its spell have loaded", function()
            local itemLoaded, spellLoaded, requested = false, false, {}
            _G.C_Item = {
                IsItemDataCachedByID = function() return itemLoaded end,
                RequestLoadItemDataByID = function(id) requested[#requested + 1] = "item " .. id end,
                GetItemSpell = function() return "Food", 77 end,
            }
            _G.C_Spell = {
                IsSpellDataCached = function() return spellLoaded end,
                RequestLoadSpellData = function(id) requested[#requested + 1] = "spell " .. id end,
            }
            local test = addon.ItemTooltipTest(function(text) return text == "Well Fed" end, true)
            Lines("Bread")
            assert.is_nil(test(1, 2, 10))
            itemLoaded = true
            assert.is_nil(test(1, 2, 10))
            assert.same({ "item 10", "spell 77" }, requested)
            spellLoaded = true
            Lines("Bread", "Well Fed")
            assert.is_true(test(1, 2, 10))
            Lines("Water")
            assert.is_false(test(1, 2, 11))
        end)

        it("ItemTooltipTest trusts a match, and no match where the client can't say what has loaded", function()
            local test = addon.ItemTooltipTest(function(text) return text == "Well Fed" end, true)
            _G.C_Item = { IsItemDataCachedByID = function() return false end }
            _G.C_Spell = nil
            Lines("Bread", "Well Fed")
            assert.is_true(test(1, 2, 10))
            _G.C_Item = {}
            Lines("Water")
            assert.is_false(test(1, 2, 11))
        end)
    end)

    describe("ReadAura", function()
        local aura, asked

        before_each(function()
            aura, asked = nil, nil
            _G.C_UnitAuras = {
                GetAuraDataBySpellName = function(...)
                    asked = { ... }
                    return aura
                end,
            }
        end)

        local function Read()
            return addon.ReadAura("party1", "Thorns", "HELPFUL|PLAYER")
        end

        it("asks for the aura by unit, name and filter", function()
            Read()
            assert.same({ "party1", "Thorns", "HELPFUL|PLAYER" }, asked)
        end)

        it("returns false for a missing aura", function()
            local expiration, found, secret = Read()
            assert.is_false(expiration)
            assert.is_nil(found)
            assert.is_nil(secret)
        end)

        it("returns 0 and the aura when it is permanent", function()
            for _, permanent in ipairs({ { expirationTime = 0 }, {} }) do
                aura = permanent
                local expiration, found, secret = Read()
                assert.equals(0, expiration)
                assert.equals(permanent, found)
                assert.is_nil(secret)
            end
        end)

        it("returns the expiration and the aura when it is timed", function()
            aura = { expirationTime = 130, auraInstanceID = 7 }
            local expiration, found, secret = Read()
            assert.equals(130, expiration)
            assert.equals(aura, found)
            assert.is_nil(secret)
        end)

        it("returns nil, nil, true when the aura or its expiration is secret", function()
            for _, hidden in ipairs({ "secret", { expirationTime = "secret" } }) do
                aura = hidden
                local expiration, found, secret = Read()
                assert.is_nil(expiration)
                assert.is_nil(found)
                assert.is_true(secret)
            end
        end)
    end)

    -- Core picks the slot count function while it loads, so each case loads it again.
    describe("NumSlots", function()
        local function Count(n)
            return function(bag) return bag == 1 and n or nil end
        end

        it("prefers C_Container", function()
            _G.C_Container = { GetContainerNumSlots = Count(16) }
            _G.ContainerFrame_GetContainerNumSlots = Count(8)
            _G.GetContainerNumSlots = Count(4)
            assert.equals(16, helpers.FakeAddon().NumSlots(1))
        end)

        it("uses the older functions without it", function()
            _G.GetContainerNumSlots = Count(4)
            assert.equals(4, helpers.FakeAddon().NumSlots(1))
            _G.ContainerFrame_GetContainerNumSlots = Count(8)
            assert.equals(8, helpers.FakeAddon().NumSlots(1))
        end)

        it("is 0 for an unknown bag or with no function at all", function()
            assert.equals(0, helpers.FakeAddon().NumSlots(1))
            _G.GetContainerNumSlots = Count(4)
            assert.equals(0, helpers.FakeAddon().NumSlots(9))
        end)
    end)
end)
