-- Specs for ItemPurposeCore.lua: the item to quest index built from QuestieDB, and the labels.
-- Run with: busted spec/itempurpose_spec.lua. QuestieDB is a fake library with its documented
-- defaults: numbers read 0 and objectives read {} when empty, other fields nil.

local helpers = require("helpers")

local FANG, NECKLACE, TAIL = 2799, 9259, 4582
local HUMAN, ORC, NIGHT_ELF, SKYBORNE_ALLIANCE, SKYBORNE_HORDE = 1, 2, 4, 95, 96
local BIT32, BIT33 = 4294967296, 8589934592
local ALLIANCE, HORDE = 77 + BIT32, 178 + BIT33 -- QuestieDB's masks for Forever
local REPEATABLE = 1

local ENUM = {
    raceMaskById = { [1] = 1, [2] = 2, [3] = 4, [4] = 8, [5] = 16, [6] = 32, [7] = 64, [8] = 128,
        [95] = BIT32, [96] = BIT33 },
    factionRaceMasks = { Alliance = ALLIANCE, Horde = HORDE },
}

local function Wants(...)
    local rows = {}
    for i, id in ipairs({ ... }) do rows[i] = { id, nil, 0 } end
    return { [3] = rows }
end

-- The test items' quests as QuestieDB 1.1.17 has them for Forever.
local function RealQuests()
    return {
        [349] = { name = "Stranglethorn Fever", questLevel = 45, specialFlags = 1, objectives = Wants(FANG) },
        [2880] = { name = "Troll Necklace Bounty", questLevel = 45, requiredRaces = ALLIANCE,
            objectives = Wants(NECKLACE) },
        [2881] = { name = "Troll Necklace Bounty", questLevel = 45, requiredRaces = ALLIANCE,
            specialFlags = 1, objectives = Wants(NECKLACE) },
        [7901] = { name = "Soft Bushy Tails", questLevel = 60, specialFlags = 1, objectives = Wants(TAIL) },
    }
end

-- quests: questID -> fields. broken = true makes every read of the quest fail.
local function FakeLibrary(quests)
    local ids = {}
    for id in pairs(quests) do ids[#ids + 1] = id end
    table.sort(ids)
    local lib = { Enum = ENUM, Quest = { GetAllIds = function() return ids end }, dropped = {}, reads = 0 }
    local function Field(name, default)
        lib.Quest[name] = function(id)
            lib.reads = lib.reads + 1
            if quests[id].broken then error("corrupt quest " .. id) end
            local value = quests[id][name]
            if value == nil then return default end
            return value
        end
    end
    Field("name")
    Field("objectives", {})
    Field("requiredSourceItems")
    for _, name in ipairs({ "questLevel", "requiredRaces", "specialFlags" }) do Field(name, 0) end
    function lib.Quest.InvalidateCache(id) lib.dropped[#lib.dropped + 1] = id end
    return lib
end

local function Frozen() return 0 end

describe("ItemPurposeCore", function()
    local Core, restore

    before_each(function()
        restore = helpers.SaveGlobals({ "GetLibQuestieDB" })
        _G.GetLibQuestieDB = nil
        local addon = {}
        assert(loadfile("ItemPurposeCore.lua"))("EspiUtils", addon)
        Core = addon.ItemPurposeCore
    end)
    after_each(function() restore() end)

    local function Index(lib)
        local builder = Core.NewBuilder(lib)
        assert.is_true(builder.Step(5, Frozen))
        return builder.index
    end

    -- Labels for a level-less Human with no quests, over quests. src overrides any field.
    local function Labels(itemID, quests, src)
        local lib = FakeLibrary(quests)
        local full = { lib = lib, index = Index(lib), raceID = HUMAN, faction = "Alliance",
            inLog = function() return false end, completed = function() return false end }
        for key, value in pairs(src or {}) do full[key] = value end
        return Core.Labels(itemID, full)
    end

    local function Only(...)
        local set = {}
        for _, id in ipairs({ ... }) do set[id] = true end
        return function(id) return set[id] == true end
    end

    local HORDE_ORC = { raceID = ORC, faction = "Horde" }

    describe("Connect", function()
        it("is nil without QuestieDB", function()
            assert.is_nil(Core.Connect())
        end)

        it("is nil when QuestieDB refuses the contract", function()
            _G.GetLibQuestieDB = function() return nil, "too old" end
            assert.is_nil(Core.Connect())
        end)

        it("is nil when QuestieDB raises an error", function()
            _G.GetLibQuestieDB = function() error("broken") end
            assert.is_nil(Core.Connect())
        end)

        it("asks once for contract 6 by name and remembers the library", function()
            local lib, calls = {}, {}
            _G.GetLibQuestieDB = function(...) calls[#calls + 1] = { ... } return lib end
            assert.equal(lib, Core.Connect())
            assert.equal(lib, Core.Connect())
            assert.same({ { 6, "EspiUtils" } }, calls)
        end)

        it("asks only once when refused, since QuestieDB prints each refusal", function()
            local calls = 0
            _G.GetLibQuestieDB = function() calls = calls + 1 end
            Core.Connect()
            Core.Connect()
            assert.equal(1, calls)
        end)
    end)

    describe("NewBuilder", function()
        it("finds the quests of the three test items", function()
            assert.same({ [FANG] = { 349 }, [NECKLACE] = { 2880, 2881 }, [TAIL] = { 7901 } },
                Index(FakeLibrary(RealQuests())))
        end)

        it("ignores a quest without objectives", function()
            assert.same({}, Index(FakeLibrary({ [1] = { name = "Talk" } })))
        end)

        it("reads requiredSourceItems, listing a quest once per item", function()
            local index = Index(FakeLibrary({
                [30] = { objectives = Wants(1, 1), requiredSourceItems = { 1, 2 } },
            }))
            assert.same({ [1] = { 30 }, [2] = { 30 } }, index)
        end)

        it("skips an unreadable quest and keeps the rest", function()
            local quests = RealQuests()
            quests[2880].broken = true
            assert.same({ [FANG] = { 349 }, [NECKLACE] = { 2881 }, [TAIL] = { 7901 } },
                Index(FakeLibrary(quests)))
        end)

        it("stops when the budget is used and resumes where it was", function()
            local time = 0
            local function Now() time = time + 1 return time end
            local builder = Core.NewBuilder(FakeLibrary(RealQuests()))
            assert.is_false(builder.Step(2, Now)) -- 349 at 1 ms, 2880 at 2 ms
            assert.same({ [FANG] = { 349 }, [NECKLACE] = { 2880 } }, builder.index)
            assert.is_true(builder.Step(2, Now))
            assert.same({ 2880, 2881 }, builder.index[NECKLACE])
            assert.same({ 7901 }, builder.index[TAIL])
        end)

        it("reads one quest even with no budget", function()
            local builder = Core.NewBuilder(FakeLibrary(RealQuests()))
            assert.is_false(builder.Step(0, Frozen))
            assert.same({ [FANG] = { 349 } }, builder.index)
        end)

        it("drops each quest it read from QuestieDB's cache", function()
            local lib = FakeLibrary(RealQuests())
            Index(lib)
            assert.same({ 349, 2880, 2881, 7901 }, lib.dropped)
        end)

        it("finishes at once without quests or when the list can't be read", function()
            assert.same({}, Index(FakeLibrary({})))
            local lib = FakeLibrary({})
            lib.Quest.GetAllIds = function() error("broken") end
            assert.same({}, Index(lib))
        end)
    end)

    describe("quest labels", function()
        it("name the quests of the three test items", function()
            assert.same({ "Quest: Stranglethorn Fever (45, repeatable)" }, Labels(FANG, RealQuests()))
            assert.same({ "Quest: Troll Necklace Bounty (45)" }, Labels(NECKLACE, RealQuests()))
            assert.same({ "Quest: Soft Bushy Tails (60, repeatable)" }, Labels(TAIL, RealQuests()))
        end)

        it("say when the quest is in the log, before any other match", function()
            assert.same({ "Quest: B (in your log) +1 more" }, Labels(1, {
                [10] = { name = "A", questLevel = 5, objectives = Wants(1) },
                [11] = { name = "B", questLevel = 5, objectives = Wants(1) },
            }, { inLog = Only(11) }))
        end)

        it("give a Horde character the Alliance-only necklace quest", function()
            assert.same({ "Quest: Troll Necklace Bounty (Alliance only)" },
                Labels(NECKLACE, RealQuests(), HORDE_ORC))
        end)

        it("say Horde only to an Alliance character", function()
            assert.same({ "Quest: H (Horde only)" }, Labels(1, {
                [10] = { name = "H", requiredRaces = HORDE, objectives = Wants(1) },
            }))
        end)

        it("tell the Skyborne races apart by bits 32 and 33", function()
            local function For(mask, raceID, faction)
                return Labels(1, { [10] = { name = "S", questLevel = 9, requiredRaces = mask,
                    objectives = Wants(1) } }, { raceID = raceID, faction = faction })[1]
            end
            assert.equal("Quest: S (9)", For(BIT32, SKYBORNE_ALLIANCE, "Alliance"))
            assert.equal("Quest: S (Alliance only)", For(BIT32, SKYBORNE_HORDE, "Horde"))
            assert.equal("Quest: S (9)", For(BIT33, SKYBORNE_HORDE, "Horde"))
            assert.equal("Quest: S (Horde only)", For(BIT33, SKYBORNE_ALLIANCE, "Alliance"))
            assert.equal("Quest: S (9)", For(ALLIANCE, SKYBORNE_ALLIANCE, "Alliance"))
            assert.equal("Quest: S (9)", For(HORDE, SKYBORNE_HORDE, "Horde"))
            assert.equal("Quest: S (other races only)", For(BIT32 + BIT33, HUMAN, "Alliance"))
        end)

        it("say other races only for another race of the same faction", function()
            local quests = { [10] = { name = "Elves", requiredRaces = 8, objectives = Wants(1) } }
            assert.same({ "Quest: Elves (other races only)" }, Labels(1, quests))
            assert.same({ "Quest: Elves" }, Labels(1, quests, { raceID = NIGHT_ELF }))
        end)

        it("don't claim a race limit for a race QuestieDB doesn't know", function()
            assert.same({ "Quest: Elves" }, Labels(1, {
                [10] = { name = "Elves", requiredRaces = 8, objectives = Wants(1) },
            }, { raceID = 999 }))
        end)

        it("say done only when every quest is done and not repeatable", function()
            local quests = RealQuests()
            assert.same({ "Quest: Troll Necklace Bounty (45, repeatable)" },
                Labels(NECKLACE, quests, { completed = Only(2880, 2881) }))
            quests[2881].specialFlags = 2
            assert.same({ "Quest: Troll Necklace Bounty (45)" },
                Labels(NECKLACE, quests, { completed = Only(2880) }))
            assert.same({ "Quest: Troll Necklace Bounty (done)" },
                Labels(NECKLACE, quests, { completed = Only(2880, 2881) }))
        end)

        it("rank usable, other faction, other races, then done", function()
            local quests = {
                [10] = { name = "Done", objectives = Wants(1) },
                [11] = { name = "Elves", requiredRaces = 8, objectives = Wants(1) },
                [12] = { name = "Horde", requiredRaces = HORDE, objectives = Wants(1) },
                [13] = { name = "Mine", questLevel = 7, objectives = Wants(1) },
            }
            local done = { completed = Only(10) }
            assert.same({ "Quest: Mine (7) +3 more" }, Labels(1, quests, done))
            quests[13] = nil
            assert.same({ "Quest: Horde (Horde only) +2 more" }, Labels(1, quests, done))
            quests[12] = nil
            assert.same({ "Quest: Elves (other races only) +1 more" }, Labels(1, quests, done))
            quests[11] = nil
            assert.same({ "Quest: Done (done)" }, Labels(1, quests, done))
        end)

        it("take the lowest quest ID among equal matches", function()
            assert.same({ "Quest: First (3) +1 more" }, Labels(1, {
                [21] = { name = "Second", questLevel = 2, objectives = Wants(1) },
                [20] = { name = "First", questLevel = 3, objectives = Wants(1) },
            }))
        end)

        it("leave out a level of 0 or -1", function()
            local quest = { name = "Odd", questLevel = -1, objectives = Wants(1) }
            assert.same({ "Quest: Odd" }, Labels(1, { [10] = quest }))
            quest.questLevel, quest.specialFlags = 0, REPEATABLE
            assert.same({ "Quest: Odd (repeatable)" }, Labels(1, { [10] = quest }))
        end)

        it("fall back to Quest item when no quest can be named", function()
            assert.same({ "Quest item" }, Labels(5, RealQuests(), { isQuestItem = true }))
            local lib = FakeLibrary({ [10] = { objectives = Wants(1) }, [11] = { broken = true } })
            assert.same({ "Quest item" }, Core.Labels(1, { lib = lib, index = { [1] = { 10, 11 } },
                raceID = HUMAN, faction = "Alliance", inLog = Only(), completed = Only(),
                isQuestItem = true }))
        end)

        it("prefer a known quest over Quest item", function()
            assert.same({ "Quest: Stranglethorn Fever (45, repeatable)" },
                Labels(FANG, RealQuests(), { isQuestItem = true }))
        end)
    end)

    describe("without quest data", function()
        it("label only what the game knows, and never read QuestieDB", function()
            local lib = FakeLibrary(RealQuests())
            for _, src in ipairs({ {}, { lib = lib } }) do -- not installed; still building
                assert.same({}, Core.Labels(NECKLACE, src))
                src.isQuestItem, src.isReagent = true, true
                assert.same({ "Quest item", "Crafting material" }, Core.Labels(FANG, src))
            end
            assert.equal(0, lib.reads)
        end)
    end)

    describe("crafting labels", function()
        it("name the character's profession before the general label", function()
            assert.same({ "Used in your Tailoring" }, Core.Labels(1, { profession = "Tailoring", isReagent = true }))
            assert.same({ "Used in your Tailoring" }, Core.Labels(1, { profession = "Tailoring" }))
            assert.same({ "Crafting material" }, Core.Labels(1, { isReagent = true }))
        end)

        it("come after the quest label", function()
            assert.same({ "Quest: Soft Bushy Tails (60, repeatable)", "Crafting material" },
                Labels(TAIL, RealQuests(), { isReagent = true }))
        end)
    end)

    it("gives no label when nothing is known", function()
        assert.same({}, Labels(5, RealQuests()))
    end)
end)
