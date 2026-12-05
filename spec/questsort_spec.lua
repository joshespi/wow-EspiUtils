-- Unit specs for QuestSort.lua, run with: busted spec/questsort_spec.lua
-- A fake quest log stands in for the WoW API, with a modern (C_QuestLog) stub set
-- and a Classic (global functions) one. QuestSort.lua is loaded fresh per test,
-- since it decides MODERN and the group tags at load.

local unpack = unpack or table.unpack -- luacheck: ignore 143

local GLOBALS = {
    "C_QuestLog", "Constants", "Enum", "UnitLevel", "InCombatLockdown", "CreateFrame",
    "GetQuestLogTitle", "GetNumQuestLogEntries", "GetNumQuestWatches", "GetQuestIndexForWatch",
    "AddQuestWatch", "RemoveQuestWatch", "GetQuestTagInfo", "MAX_WATCHABLE_QUESTS", "unpack",
}

-- quest: { id, level, title, tag, diff, isHeader, isHidden, isTask, isBounty }
-- opts: classic, log (quests), watches (quest IDs), visible (classic: entries the
-- log loop sees; the rest sit under collapsed headers), cap, refuseAfter (adds
-- refused once this many watches exist), refuseOnce (quest ID whose next add is
-- refused), playerLevel, combat, noEnum
local function Setup(opts)
    local saved = {}
    for _, name in ipairs(GLOBALS) do saved[name] = _G[name] end

    local log = opts.log or {}
    local byID, indexOf = {}, {}
    for i, q in ipairs(log) do
        if q.id then byID[q.id], indexOf[q.id] = q, i end
    end
    local w = {
        watches = {}, -- quest IDs, in watch order
        adds = 0, removes = 0, messages = {}, combat = opts.combat or false,
    }
    for _, id in ipairs(opts.watches or {}) do w.watches[#w.watches + 1] = id end

    local function AddID(id)
        w.adds = w.adds + 1
        for _, x in ipairs(w.watches) do if x == id then return end end
        if opts.refuseOnce == id then opts.refuseOnce = nil return end
        if opts.refuseAfter and #w.watches >= opts.refuseAfter then return end
        w.watches[#w.watches + 1] = id
    end
    local function RemoveID(id)
        w.removes = w.removes + 1
        for i, x in ipairs(w.watches) do
            if x == id then table.remove(w.watches, i) return end
        end
    end

    _G.unpack = unpack
    _G.UnitLevel = function() return opts.playerLevel or 30 end
    _G.InCombatLockdown = function() return w.combat end
    _G.CreateFrame = function()
        local f = {}
        function f:SetScript(_, fn) w.onEvent = fn end
        function f.RegisterEvent() end
        function f.UnregisterEvent() end
        return f
    end
    _G.MAX_WATCHABLE_QUESTS = nil
    _G.Constants = nil
    if opts.noEnum then
        _G.Enum = nil
    else
        _G.Enum = { QuestTag = { Dungeon = 81, Heroic = 85, Raid = 62, Raid10 = 88, Raid25 = 89 } }
    end

    local function TagOf(id) local q = byID[id] return q and q.tag end

    if opts.classic then
        _G.C_QuestLog = nil
        _G.MAX_WATCHABLE_QUESTS = opts.cap
        _G.GetNumQuestLogEntries = function() return opts.visible or #log end
        _G.GetQuestLogTitle = function(i)
            local q = log[i]
            if not q then return end
            return q.title, q.level, nil, q.isHeader, nil, nil, nil, q.id
        end
        _G.GetNumQuestWatches = function() return #w.watches end
        _G.GetQuestIndexForWatch = function(i) return indexOf[w.watches[i]] end
        _G.AddQuestWatch = function(index) AddID(log[index].id) end
        _G.RemoveQuestWatch = function(index) RemoveID(log[index].id) end
        _G.GetQuestTagInfo = function(id) return TagOf(id) end
    else
        _G.GetQuestLogTitle, _G.GetNumQuestLogEntries, _G.GetQuestIndexForWatch = nil, nil, nil
        _G.GetNumQuestWatches, _G.AddQuestWatch, _G.RemoveQuestWatch, _G.GetQuestTagInfo = nil, nil, nil, nil
        if opts.cap then _G.Constants = { QuestWatchConsts = { MAX_QUEST_WATCHES = opts.cap } } end
        _G.C_QuestLog = {
            GetNumQuestLogEntries = function() return #log end,
            GetInfo = function(i)
                local q = log[i]
                if not q then return end
                return { questID = q.id, level = q.level, title = q.title, isHeader = q.isHeader,
                    isHidden = q.isHidden, isTask = q.isTask, isBounty = q.isBounty }
            end,
            GetNumQuestWatches = function() return #w.watches end,
            GetQuestIDForQuestWatchIndex = function(i) return w.watches[i] end,
            GetLogIndexForQuestID = function(id) return indexOf[id] end,
            AddQuestWatch = AddID,
            RemoveQuestWatch = RemoveID,
            GetQuestTagInfo = function(id) local t = TagOf(id) return t and { tagID = t } end,
            GetQuestDifficultyLevel = function(id) local q = byID[id] return q and (q.diff or q.level) end,
        }
        w.api = _G.C_QuestLog -- tests swap functions in to make calls fail
    end

    local addon = {}
    addon.Printer = function() return function(msg) w.messages[#w.messages + 1] = msg end end
    addon.Debounce = function(fn) return fn end
    addon.AfterCombat = function(_, fn) w.afterCombat = fn end
    addon.WhenFrame = function() end
    addon.SubTable = function(t, k) t[k] = t[k] or {} return t[k] end
    addon.ApplyDefaults = function(t, defaults)
        for k, v in pairs(defaults) do if t[k] == nil then t[k] = v end end
    end
    addon.HandleToggleCommand = function() return false end
    addon.OnOff = function(on) return on and "on" or "off" end

    local chunk = assert(loadfile("QuestSort.lua"))
    chunk("EspiUtils", addon)
    w.settings = { questSort = { enabled = opts.enabled or false, order = opts.order or "asc" } }
    addon.InitializeQuestSort(w.settings)
    w.qs = addon.QuestSort
    w.db = w.settings.questSort
    w.messages = {} -- drop anything printed during setup

    function w.restore()
        for _, name in ipairs(GLOBALS) do _G[name] = saved[name] end
    end
    function w.last() return w.messages[#w.messages] end
    function w.reset() w.adds, w.removes, w.messages = 0, 0, {} end
    return w
end

local function Q(id, level, extra)
    local q = { id = id, level = level, title = "Q" .. id }
    for k, v in pairs(extra or {}) do q[k] = v end
    return q
end

for _, flavor in ipairs({ "modern", "classic" }) do
    local classic = flavor == "classic"
    describe("QuestSort (" .. flavor .. ")", function()
        local w
        local function Make(opts) opts.classic = classic w = Setup(opts) return w end
        after_each(function() if w then w.restore() w = nil end end)

        describe("SortOnce", function()
            local log = function()
                return {
                    Q(1, 20), Q(2, 10), Q(3, 15, { tag = 81 }), Q(4, 12, { tag = 85 }),
                    Q(5, 18, { tag = 62 }), Q(6, 14, { tag = 88 }), Q(7, 16, { tag = 89 }),
                    Q(8, 11, { tag = 1 }), Q(9, 25),
                }
            end

            it("tracks every log quest except dungeon and raid quests, ascending", function()
                Make({ log = log() })
                w.qs.SortOnce()
                assert.same({ 2, 8, 1, 9 }, w.watches)
                assert.matches("tracking 4 quest%(s%), lowest level", w.last())
            end)

            it("tracks them descending", function()
                Make({ log = log(), order = "desc" })
                w.qs.SortOnce()
                assert.same({ 9, 1, 8, 2 }, w.watches)
            end)

            it("uses tag fallbacks when Enum is missing", function()
                Make({ log = log(), noEnum = true })
                w.qs.SortOnce()
                assert.same({ 2, 8, 1, 9 }, w.watches)
            end)

            it("with only dungeon quests prints and leaves watches alone", function()
                Make({ log = { Q(1, 10, { tag = 81 }), Q(2, 12, { tag = 62 }) }, watches = { 1 } })
                w.qs.SortOnce()
                assert.same({ 1 }, w.watches)
                assert.equal(0, w.adds + w.removes)
                assert.equal("no quests to track outside dungeons and raids.", w.last())
            end)

            it("over the watch cap keeps the lowest levels, ascending", function()
                Make({ log = { Q(1, 30), Q(2, 10), Q(3, 20), Q(4, 40), Q(5, 15) }, cap = 3 })
                w.qs.SortOnce()
                assert.same({ 2, 5, 3 }, w.watches)
            end)

            it("over the watch cap keeps the lowest levels, descending", function()
                Make({ log = { Q(1, 30), Q(2, 10), Q(3, 20), Q(4, 40), Q(5, 15) }, cap = 3, order = "desc" })
                w.qs.SortOnce()
                assert.same({ 3, 5, 2 }, w.watches)
            end)

            it("already tracking the right set in order makes no calls", function()
                Make({ log = { Q(1, 20), Q(2, 10) }, watches = { 2, 1 } })
                w.qs.SortOnce()
                assert.equal("already tracking those quests.", w.last())
                assert.equal(0, w.adds + w.removes)
            end)

            it("never tracks headers", function()
                Make({ log = { { title = "Zone", isHeader = true }, Q(1, 10) } })
                w.qs.SortOnce()
                assert.same({ 1 }, w.watches)
            end)

            it("in combat prints and changes nothing", function()
                Make({ log = log(), watches = { 1 }, combat = true })
                w.qs.SortOnce()
                assert.same({ 1 }, w.watches)
                assert.equal(0, w.adds + w.removes)
                assert.equal("can't change the tracker in combat.", w.last())
            end)
        end)

        describe("KeepEasy", function()
            it("tracks green and grey quests from the whole log, dungeons included", function()
                Make({ log = { Q(1, 27), Q(2, 28), Q(3, 20, { tag = 81 }), Q(4, 30), Q(5, 5) }, playerLevel = 30 })
                w.qs.KeepEasy()
                assert.same({ 5, 3, 1 }, w.watches)
                assert.equal("tracking 3 green or grey quest(s).", w.last())
            end)

            it("with none green tracks the five lowest", function()
                Make({ log = { Q(1, 35), Q(2, 31), Q(3, 33), Q(4, 29), Q(5, 32), Q(6, 34), Q(7, 30) }, playerLevel = 30 })
                w.qs.KeepEasy()
                assert.same({ 4, 7, 2, 5, 3 }, w.watches)
                assert.matches("no green or grey quests", w.last())
            end)

            it("with an empty log prints", function()
                Make({ log = {} })
                w.qs.KeepEasy()
                assert.equal("no quests in your log.", w.last())
                assert.equal(0, w.adds + w.removes)
            end)

            it("in combat prints and changes nothing", function()
                Make({ log = { Q(1, 5) }, combat = true })
                w.qs.KeepEasy()
                assert.same({}, w.watches)
                assert.equal("can't change the tracker in combat.", w.last())
            end)
        end)

        describe("partial tracking", function()
            it("keeps the quests the game took when it refuses some", function()
                Make({ log = { Q(1, 10), Q(2, 20), Q(3, 30) }, watches = { 3 }, refuseAfter = 2 })
                w.qs.SortOnce()
                assert.same({ 1, 2 }, w.watches)
                assert.matches("tracking 2 quest%(s%).*wouldn't track the other 1%.", w.last())
            end)

            it("doesn't pause automatic sorting", function()
                Make({ log = { Q(1, 10), Q(2, 20), Q(3, 30) }, watches = { 3 }, refuseAfter = 2, enabled = true })
                w.qs.SortOnce()
                w.watches = { 2, 1 }
                w.onEvent()
                assert.same({ 1, 2 }, w.watches)
            end)
        end)

        describe("AutoSort", function()
            it("reorders only tracked quests", function()
                Make({ log = { Q(1, 30), Q(2, 10), Q(3, 20) }, watches = { 1, 3 }, enabled = true })
                w.onEvent()
                assert.same({ 3, 1 }, w.watches)
            end)

            it("does nothing while sorting is off", function()
                Make({ log = { Q(1, 30), Q(3, 20) }, watches = { 1, 3 } })
                w.onEvent()
                assert.same({ 1, 3 }, w.watches)
            end)

            it("waits for combat to end", function()
                Make({ log = { Q(1, 30), Q(3, 20) }, watches = { 1, 3 }, enabled = true, combat = true })
                w.onEvent()
                assert.same({ 1, 3 }, w.watches)
                w.combat = false
                w.afterCombat()
                assert.same({ 3, 1 }, w.watches)
            end)

            it("puts the order back and pauses when the game refuses a re-add", function()
                Make({ log = { Q(1, 30), Q(3, 20) }, watches = { 1, 3 }, refuseOnce = 1 })
                w.db.enabled = true
                w.onEvent()
                assert.same({ 1, 3 }, w.watches)
                assert.matches("sorting paused", w.last())
                w.reset()
                w.onEvent()
                assert.equal(0, w.adds + w.removes)
            end)

            it("pauses after MAX_PASSES when the order never settles", function()
                Make({ log = { Q(1, 30), Q(3, 20) }, watches = { 1, 3 }, enabled = true })
                -- setup's Resume already ran pass 1; two more reach MAX_PASSES
                for _ = 1, 2 do
                    w.watches = { 1, 3 } -- the game undoes the order
                    w.onEvent()
                end
                w.watches = { 1, 3 }
                w.reset()
                w.onEvent()
                assert.matches("keeps changing the tracker order back", w.last())
                assert.equal(0, w.adds + w.removes)
                w.onEvent()
                assert.same({ 1, 3 }, w.watches)
            end)
        end)
    end)
end

describe("QuestSort (modern only)", function()
    local w
    after_each(function() if w then w.restore() w = nil end end)

    it("never tracks hidden, task or bounty entries", function()
        w = Setup({ log = { Q(1, 10, { isHidden = true }), Q(2, 11, { isTask = true }),
            Q(3, 12, { isBounty = true }), Q(4, 13) } })
        w.qs.SortOnce()
        assert.same({ 4 }, w.watches)
    end)

    it("KeepEasy fallback ranks by difficulty level", function()
        w = Setup({ log = { Q(1, 31, { diff = 40 }), Q(2, 40, { diff = 31 }) }, playerLevel = 30 })
        w.qs.KeepEasy()
        assert.same({ 2, 1 }, w.watches)
    end)

    it("KeepEasy judges green by difficulty level", function()
        w = Setup({ log = { Q(1, 20, { diff = 30 }), Q(2, 30, { diff = 20 }) }, playerLevel = 30 })
        w.qs.KeepEasy()
        assert.same({ 2 }, w.watches)
    end)

    it("leaves room in the cap for untouched hidden watches", function()
        w = Setup({ log = { Q(1, 10), Q(2, 20), Q(3, 30), Q(9, 5, { isHidden = true }) }, watches = { 9 }, cap = 3 })
        w.qs.SortOnce()
        assert.same({ 9, 1, 2 }, w.watches)
    end)

    it("with hidden watches filling the cap prints and changes nothing", function()
        w = Setup({ log = { Q(1, 10), Q(8, 5, { isHidden = true }), Q(9, 5, { isHidden = true }) },
            watches = { 8, 9 }, cap = 2 })
        w.qs.SortOnce()
        assert.same({ 8, 9 }, w.watches)
        assert.equal(0, w.adds + w.removes)
        assert.equal("no room in the tracker: other tracked quests fill it.", w.last())
    end)

    it("prints when the watch list can't be read", function()
        w = Setup({ log = { Q(1, 10) } })
        w.api.GetNumQuestWatches = function() error("boom") end
        w.qs.SortOnce()
        assert.matches("couldn't read the quest log: .*boom", w.last())
    end)

    it("prints when a tracker call fails", function()
        w = Setup({ log = { Q(1, 10) } })
        w.api.AddQuestWatch = function() error("boom") end
        w.qs.SortOnce()
        assert.matches("couldn't update the tracker: .*boom", w.last())
    end)

    it("prints when a quest tag can't be read", function()
        w = Setup({ log = { Q(1, 10) }, watches = { 1 } })
        w.api.GetQuestTagInfo = function() error("boom") end
        w.qs.SortOnce()
        assert.same({ 1 }, w.watches)
        assert.matches("couldn't read the quest log: .*boom", w.last())
    end)

    it("AutoSort reorders around a hidden watch and leaves it in place", function()
        w = Setup({ log = { Q(1, 30), Q(3, 20), Q(9, 5, { isHidden = true }) }, watches = { 9, 1, 3 },
            enabled = true })
        w.onEvent()
        assert.same({ 9, 3, 1 }, w.watches)
    end)

    it("AutoSort rollback with a hidden watch puts the old order back", function()
        w = Setup({ log = { Q(1, 30), Q(3, 20), Q(9, 5, { isHidden = true }) }, watches = { 9, 1, 3 },
            refuseOnce = 1 })
        w.db.enabled = true
        w.onEvent()
        assert.same({ 9, 1, 3 }, w.watches)
        assert.matches("sorting paused", w.last())
    end)
end)

describe("QuestSort (classic only)", function()
    local w
    after_each(function() if w then w.restore() w = nil end end)

    it("keeps a tracked quest under a collapsed header", function()
        -- entries 3-4 sit under a collapsed header: the log loop sees only 1-2
        w = Setup({ classic = true, visible = 2,
            log = { { title = "Zone", isHeader = true }, Q(1, 20), { title = "Other", isHeader = true }, Q(2, 10) },
            watches = { 2 } })
        w.qs.SortOnce()
        assert.same({ 2, 1 }, w.watches)
    end)

    it("KeepEasy fallback ranks by plain level", function()
        w = Setup({ classic = true, log = { Q(1, 35), Q(2, 31) }, playerLevel = 30 })
        w.qs.KeepEasy()
        assert.same({ 2, 1 }, w.watches)
    end)
end)
