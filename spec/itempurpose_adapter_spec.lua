-- Specs for the WoW-facing side of Item Purpose (ItemPurpose.lua): the tooltip line, what it
-- remembers, the batched lookup and the command. ItemPurposeCore is stubbed; its own specs are in
-- itempurpose_spec.lua. Run with: busted spec/itempurpose_adapter_spec.lua

local helpers = require("helpers")

local GLOBALS = { "C_Item", "C_QuestLog", "C_Timer", "CreateFrame", "Enum", "InCombatLockdown", "IsPlayerInWorld",
    "TooltipDataProcessor", "UnitFactionGroup", "UnitRace", "debugprofilestop", "geterrorhandler", "issecretvalue", "wipe" }
local ITEM, SECRET = 9259, 666

describe("Item Purpose adapter", function()
    local restore, addon, db, events, timer, hooks, errors
    local lib, steps, sources, labels, item, inCombat, inWorld, recipesChanged

    before_each(function()
        restore = helpers.SaveGlobals(GLOBALS)
        events, timer, hooks, errors = helpers.FakeEvents(), helpers.FakeTimer(), {}, {}
        lib, steps, sources, labels = {}, { count = 0, needed = 1 }, {}, { "Quest: A (45)", "Crafting material" }
        item = { name = "Necklace", classID = 15, reagent = false }
        inCombat, inWorld = false, true
        _G.CreateFrame, _G.C_Timer, _G.wipe = events.CreateFrame, timer.C_Timer, helpers.Wipe
        _G.Enum = { TooltipDataType = { Item = 0 }, ItemClass = { Questitem = 12, Tradegoods = 7 } }
        _G.TooltipDataProcessor = { AddTooltipPostCall = function(kind, fn) hooks[#hooks + 1] = { kind, fn } end }
        _G.InCombatLockdown = function() return inCombat end
        _G.IsPlayerInWorld = function() return inWorld end
        _G.UnitRace = function() return "Orc", "Orc", 2 end
        _G.UnitFactionGroup = function() return "Horde" end
        _G.debugprofilestop = function() return 0 end
        _G.issecretvalue = function(value) return value == SECRET end
        _G.geterrorhandler = function() return function(err) errors[#errors + 1] = err end end
        _G.C_QuestLog = {
            IsOnQuest = function(id) return id == 1 end,
            IsQuestFlaggedCompleted = function(id) return id == 2 end,
        }
        _G.C_Item = {
            GetItemInfoInstant = function(id) return id, nil, nil, nil, nil, item.classID end,
            GetItemInfo = function()
                if not item.name then return end
                return item.name, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, item.reagent
            end,
        }
    end)
    after_each(function() restore() end)

    -- extra: keys for the fake addon.
    local function Load(enabled, extra)
        addon = helpers.FakeAddon({
            ItemPurposeCore = {
                Connect = function() return lib end,
                NewBuilder = function()
                    steps.builders = (steps.builders or 0) + 1
                    return { index = { [ITEM] = { 1 } }, Step = function(budget)
                        steps.count, steps.budget = steps.count + 1, budget
                        if steps.fail then error("bad data") end
                        return steps.count >= steps.needed
                    end }
                end,
                Labels = function(_, src)
                    sources[#sources + 1] = src
                    if labels == nil then error("labels broke") end
                    return labels
                end,
            },
            Materials = {
                ProfessionUsing = function() return "Tailoring" end,
                OnRecipesChanged = function(fn) recipesChanged = fn end,
            },
        })
        for k, v in pairs(extra or {}) do addon[k] = v end
        assert(loadfile("ItemPurpose.lua"))("EspiUtils", addon)
        db = { enabled = enabled }
        addon.InitializeItemPurpose(db)
    end

    -- The lines a tooltip for id gets, from every hook.
    local function Hover(id, forbidden)
        local added = {}
        local tooltip = {
            IsForbidden = function() return forbidden == true end,
            AddLine = function(_, text) added[#added + 1] = text end,
        }
        for _, hook in ipairs(hooks) do hook[2](tooltip, { id = id }) end
        return added
    end

    it("is off by default and then hooks and reads nothing", function()
        Load(nil)
        timer.Flush()
        assert.is_false(db.enabled)
        assert.same({}, hooks)
        assert.same({}, events.registered)
        assert.is_nil(steps.builders)
    end)

    it("adds the labels as one line and passes on what the game knows", function()
        item.classID, item.reagent = 12, true
        Load(true)
        timer.Flush()
        assert.same({ "Quest: A (45); Crafting material" }, Hover(ITEM))
        local src = sources[1]
        assert.equals(lib, src.lib)
        assert.same({ [ITEM] = { 1 } }, src.index)
        assert.same({ 2, "Horde", true, "Tailoring", true },
            { src.raceID, src.faction, src.isQuestItem, src.profession, src.isReagent })
        assert.same({ true, false, true, false }, { src.inLog(1), src.inLog(2), src.completed(2), src.completed(1) })
    end)

    it("adds no line without labels", function()
        labels = {}
        Load(true)
        assert.same({}, Hover(ITEM))
    end)

    it("leaves missing and secret item IDs and forbidden tooltips alone", function()
        Load(true)
        assert.same({}, Hover(nil))
        assert.same({}, Hover(SECRET))
        assert.same({}, Hover(ITEM, true))
        assert.same({}, sources)
    end)

    it("uses the Trade Goods class when the game doesn't flag reagents", function()
        item.classID, item.reagent = 7, nil
        Load(true)
        Hover(ITEM)
        assert.is_true(sources[1].isReagent)
    end)

    it("works without the Materials file", function()
        Load(true)
        addon.Materials = nil
        assert.equals(1, #Hover(ITEM))
    end)

    it("remembers a result until quests, recipes or the lookup change", function()
        Load(true)
        Hover(ITEM)
        Hover(ITEM)
        assert.equals(1, #sources)
        assert.is_nil(sources[1].index)
        timer.Flush() -- the lookup finishes
        Hover(ITEM)
        assert.equals(2, #sources)
        for i, event in ipairs({ "QUEST_ACCEPTED", "QUEST_REMOVED", "QUEST_TURNED_IN", "QUEST_LOG_UPDATE" }) do
            events.Fire(event)
            Hover(ITEM)
            assert.equals(2 + i, #sources, event)
        end
        recipesChanged()
        Hover(ITEM)
        assert.equals(7, #sources)
    end)

    it("asks again while the item's data hasn't loaded", function()
        item.name = nil
        Load(true)
        Hover(ITEM)
        item.name = "Necklace"
        Hover(ITEM)
        Hover(ITEM)
        assert.equals(2, #sources)
    end)

    it("reports an item's error once", function()
        labels = nil
        Load(true)
        assert.same({}, Hover(ITEM))
        events.Fire("QUEST_LOG_UPDATE")
        assert.same({}, Hover(ITEM))
        assert.equals(1, #errors)
    end)

    describe("lookup", function()
        it("waits for login, then runs one batch per frame, once per session", function()
            inWorld, steps.needed = false, 3
            Load(true)
            assert.equals(0, timer.pending())
            events.Fire("PLAYER_ENTERING_WORLD")
            events.Fire("PLAYER_ENTERING_WORLD")
            assert.equals(1, timer.pending())
            timer.Flush()
            events.Fire("PLAYER_ENTERING_WORLD")
            timer.Flush()
            assert.same({ 3, 1, 3 }, { steps.count, steps.builders, steps.budget })
        end)

        it("pauses in combat and carries on after it", function()
            Load(true)
            inCombat = true
            timer.Flush()
            assert.equals(0, steps.count)
            inCombat = false
            events.Fire("PLAYER_REGEN_ENABLED")
            assert.equals(1, steps.count)
        end)

        it("stops when turned off and resumes when turned on", function()
            steps.needed = 2
            Load(true)
            table.remove(timer.queue, 1)()
            addon.ItemPurpose.SetEnabled(false)
            timer.Flush()
            assert.equals(1, steps.count)
            assert.same({}, Hover(ITEM))
            addon.ItemPurpose.SetEnabled(true)
            timer.Flush()
            assert.same({ 2, 1, 1 }, { steps.count, steps.builders, #hooks })
        end)

        it("stops after an error and keeps the other labels", function()
            steps.fail = true
            Load(true)
            timer.Flush()
            assert.same({ 1, 1 }, { steps.count, #errors })
            assert.equals(1, #Hover(ITEM))
            assert.is_nil(sources[1].index)
            addon.HandleItemPurposeCommand("status")
            assert.same({ "on, reading QuestieDB failed, so no quest names until you /reload." }, addon.messages)
        end)
    end)

    describe("without QuestieDB", function()
        before_each(function() lib = nil end)

        it("says what is missing when turned on, not on every login", function()
            Load(true)
            assert.same({}, addon.messages)
            addon.ItemPurpose.SetEnabled(true)
            assert.same({}, addon.messages)
            addon.ItemPurpose.SetEnabled(false)
            addon.ItemPurpose.SetEnabled(true)
            assert.equals(1, #addon.messages)
            assert.is_truthy(addon.messages[1]:find("separate QuestieDB addon", 1, true))
            assert.is_truthy(addon.messages[1]:find("Questie itself isn't required", 1, true))
        end)

        it("still labels items and says so on the settings page", function()
            Load(true)
            timer.Flush()
            assert.equals(1, #Hover(ITEM))
            assert.is_nil(steps.builders)
            assert.equals(1, addon.ItemPurpose.SourceText():find("QuestieDB not found.", 1, true))
        end)
    end)

    it("says a client without tooltip hooks isn't supported", function()
        _G.TooltipDataProcessor = nil
        Load(true)
        assert.equals(0, timer.pending())
        addon.HandleItemPurposeCommand("status")
        assert.same({ addon.ItemPurpose.SourceText() }, addon.messages)
        assert.is_truthy(addon.messages[1]:find("Not supported", 1, true))
    end)

    it("runs its commands", function()
        Load(nil)
        for _, action in ipairs({ "on", "", "off", "status", "what" }) do addon.HandleItemPurposeCommand(action) end
        assert.same({ "on.", "on, QuestieDB found, still reading its quests.", "off.",
            "off, QuestieDB found, still reading its quests.", "use /espiutils purpose [on | off | status]." },
            addon.messages)
    end)

    it("fails its own init without the core file", function()
        assert.has_error(function() Load(nil, { ItemPurposeCore = false }) end)
    end)
end)
