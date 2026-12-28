-- What an item is for: the quests that want it, read from the optional QuestieDB addon, and the
-- short labels ItemPurpose.lua shows in tooltips. No frames and no saved data. Answers only what
-- is known: an item with no label may still have a use.

local _, EspiUtils = ...

local Core = {}
EspiUtils.ItemPurposeCore = Core

-- The QuestieDB contract this file was written against.
local CONTRACT = 6
-- Where a quest's objectives keep their item rows, { itemID, ... } each.
local ITEM_OBJECTIVES = 3

local connected, library = false, nil

-- QuestieDB's library, or nil when it is missing or refuses the contract. Asked once per session.
function Core.Connect()
    if not connected then
        connected = true
        if GetLibQuestieDB then
            local ok, lib = pcall(GetLibQuestieDB, CONTRACT, "EspiUtils")
            library = ok and lib or nil
        end
    end
    return library
end

-- Index -------------------------------------------------------------------------------

-- The IDs of the items a quest asks for, repeats included.
local function WantedItems(quests, questID)
    local items = {}
    local objectives = quests.objectives(questID)
    for _, row in ipairs(objectives and objectives[ITEM_OBJECTIVES] or {}) do
        items[#items + 1] = row[1]
    end
    for _, itemID in ipairs(quests.requiredSourceItems(questID) or {}) do
        items[#items + 1] = itemID
    end
    return items
end

-- Builds index (itemID -> { questID, ... }) in pieces. Step(budgetMs, now) reads at least one quest
-- and goes on until now(), in milliseconds, has moved by budgetMs; it returns true once every quest
-- is read. A quest that can't be read is skipped.
function Core.NewBuilder(lib)
    local quests = lib.Quest
    local builder = { index = {} }
    local index = builder.index
    local questIDs -- shared by every QuestieDB user: read only
    local position = 0

    local function ReadNext()
        position = position + 1
        local questID = questIDs[position]
        local ok, items = pcall(WantedItems, quests, questID)
        for _, itemID in ipairs(ok and items or {}) do
            local wantedBy = index[itemID]
            if not wantedBy then
                index[itemID] = { questID }
            elseif wantedBy[#wantedBy] ~= questID then -- the same quest can list an item twice
                wantedBy[#wantedBy + 1] = questID
            end
        end
        -- QuestieDB keeps every quest it has read in memory. Few of them are needed again.
        pcall(quests.InvalidateCache, questID)
    end

    function builder.Step(budgetMs, now)
        local start = now()
        if not questIDs then
            local ok, ids = pcall(quests.GetAllIds)
            questIDs = ok and ids or {}
        end
        while position < #questIDs do
            ReadNext()
            if now() - start >= budgetMs then break end
        end
        return position >= #questIDs
    end

    return builder
end

-- Races -------------------------------------------------------------------------------

-- Whether mask has bit (a power of two). The bit library stops at 32 bits; Forever's Skyborne
-- races use bits 32 and 33.
local function HasBit(mask, bit)
    return math.floor(mask / bit) % 2 == 1
end

-- "Alliance" or "Horde" when only races of that faction are in mask, else nil.
local function OnlyFaction(enum, mask)
    local alliance, horde = false, false
    for _, bit in pairs(enum.raceMaskById) do
        if HasBit(mask, bit) then
            alliance = alliance or HasBit(enum.factionRaceMasks.Alliance, bit)
            horde = horde or HasBit(enum.factionRaceMasks.Horde, bit)
        end
    end
    if alliance == horde then return nil end
    return alliance and "Alliance" or "Horde"
end

-- Why the character's race can't take a quest: the only faction that can, or "races" for other
-- races of any faction. nil when it can, or when that isn't known.
local function RaceLimit(src, mask)
    if mask == 0 then return nil end -- no limit recorded
    local own = src.raceID and src.lib.Enum.raceMaskById[src.raceID]
    if own and HasBit(mask, own) then return nil end
    local only = OnlyFaction(src.lib.Enum, mask)
    if only and only ~= src.faction then return only end
    return own and "races" or nil
end

-- Labels ------------------------------------------------------------------------------

-- Best match first.
local IN_LOG, USABLE, OTHER_FACTION, OTHER_RACES, DONE = 1, 2, 3, 4, 5

local function Rank(src, questID, limit, repeatable)
    if src.inLog(questID) then return IN_LOG end
    if limit == "races" then return OTHER_RACES end
    if limit then return OTHER_FACTION end
    if src.completed(questID) and not repeatable then return DONE end
    return USABLE
end

-- The bracketed part of a usable quest's label. A few quests have no real level (0 or -1).
local function UsableNote(level, repeatable)
    local parts = {}
    if level > 0 then parts[#parts + 1] = tostring(level) end
    if repeatable then parts[#parts + 1] = "repeatable" end
    return #parts > 0 and table.concat(parts, ", ") or nil
end

-- The quest's name, rank and bracketed note; nil when it has no name.
local function ReadQuest(src, questID)
    local quests = src.lib.Quest
    local name = quests.name(questID)
    if not name or name == "" then return nil end
    local limit = RaceLimit(src, quests.requiredRaces(questID) or 0)
    local repeatable = HasBit(quests.specialFlags(questID) or 0, 1)
    local rank = Rank(src, questID, limit, repeatable)
    local note
    if rank == IN_LOG then
        note = "in your log"
    elseif rank == USABLE then
        note = UsableNote(quests.questLevel(questID) or 0, repeatable)
    elseif rank == OTHER_FACTION then
        note = limit .. " only"
    elseif rank == OTHER_RACES then
        note = "other races only"
    else
        note = "done"
    end
    return name, rank, note
end

-- "Quest: <name> (<note>)" for the best quest that wants the item (the lowest ID among equals),
-- then how many more there are. Quests with the same name count once.
local function QuestLabel(itemID, src)
    local best
    local names, count = {}, 0
    for _, questID in ipairs(src.lib and src.index and src.index[itemID] or {}) do
        local ok, name, rank, note = pcall(ReadQuest, src, questID)
        if ok and name then
            if not names[name] then
                names[name] = true
                count = count + 1
            end
            if not best or rank < best.rank or (rank == best.rank and questID < best.id) then
                best = { id = questID, name = name, rank = rank, note = note }
            end
        end
    end
    if not best then return src.isQuestItem and "Quest item" or nil end
    local label = "Quest: " .. best.name
    if best.note then label = ("%s (%s)"):format(label, best.note) end
    if count > 1 then label = ("%s +%d more"):format(label, count - 1) end
    return label
end

local function CraftingLabel(src)
    if src.profession then return "Used in your " .. src.profession end
    return src.isReagent and "Crafting material" or nil
end

-- What the item is for: up to two labels, quest first, then crafting. Empty when nothing is known.
-- src: lib (nil: no QuestieDB), index (from NewBuilder; nil until it is built), raceID and faction
-- ("Alliance", "Horde" or nil) of the character, inLog(questID), completed(questID), isQuestItem,
-- profession (the character's own that uses the item, or nil) and isReagent.
function Core.Labels(itemID, src)
    local labels = {}
    labels[1] = QuestLabel(itemID, src)
    labels[#labels + 1] = CraftingLabel(src)
    return labels
end
