-- Sorts the tracked quests by quest level (lowest at the top by default, or
-- highest at the top) by re-adding the quest watches in that order; the stock
-- tracker lists quests in watch order.

local _, EspiUtils = ...

local Print = EspiUtils.Printer("Quest sort", "33ccff")

local DEFAULTS = { enabled = false, order = "asc" }
local ORDER_TEXT = { asc = "lowest level at the top", desc = "highest level at the top" }
local db                -- EspiUtilsDB.questSort
local passes = 0        -- consecutive sorts that changed the order
local MAX_PASSES = 3    -- past this, sorting pauses until toggled or the order settles
local paused = false    -- the game wouldn't keep the order
local FALLBACK_KEEP = 5 -- KeepEasy with nothing green or grey keeps this many lowest-level quests

local CQ = C_QuestLog

-- Quest watches as { key, level, title }. key is the quest ID (or log index on
-- clients without quest IDs in the watch API); it is what Add/RemoveQuestWatch take.
local function ReadWatches()
    local list = {}
    if CQ and CQ.GetNumQuestWatches and CQ.GetQuestIDForQuestWatchIndex and CQ.GetLogIndexForQuestID and CQ.GetInfo then
        for i = 1, CQ.GetNumQuestWatches() do
            local id = CQ.GetQuestIDForQuestWatchIndex(i)
            local index = id and CQ.GetLogIndexForQuestID(id)
            local info = index and CQ.GetInfo(index)
            if info then
                list[#list + 1] = { key = id, isQuestID = true, level = info.level or 0, title = info.title or "" }
            end
        end
    elseif GetNumQuestWatches and GetQuestIndexForWatch and GetQuestLogTitle then
        for i = 1, GetNumQuestWatches() do
            local index = GetQuestIndexForWatch(i)
            local title, level = GetQuestLogTitle(index)
            if title then
                list[#list + 1] = { key = index, level = level or 0, title = title }
            end
        end
    end
    return list
end

local function Add(key)
    if CQ and CQ.AddQuestWatch then return CQ.AddQuestWatch(key) end
    return AddQuestWatch(key)
end

local function Remove(key)
    if CQ and CQ.RemoveQuestWatch then return CQ.RemoveQuestWatch(key) end
    return RemoveQuestWatch(key)
end

-- the level the quest's colour comes from: the scaled difficulty level where the client has it
local function EffectiveLevel(q)
    if q.isQuestID and CQ.GetQuestDifficultyLevel then
        return CQ.GetQuestDifficultyLevel(q.key) or q.level
    end
    return q.level
end

-- Green and grey quests are 3 or more levels below the player (yellow starts at -2).
local function IsEasy(q)
    local level = EffectiveLevel(q)
    return level > 0 and level - UnitLevel("player") <= -3
end

-- Prints and returns true while the tracker can't be changed.
local function TrackerLocked()
    if not InCombatLockdown() then return false end
    Print("can't change the tracker in combat.")
    return true
end

local function WatchCount()
    if CQ and CQ.GetNumQuestWatches then return CQ.GetNumQuestWatches() end
    return GetNumQuestWatches and GetNumQuestWatches() or 0
end

-- Only the level flips with the requested order; ties stay in title order.
local function ComesBefore(a, b, order)
    if a.level ~= b.level then
        if order == "desc" then return a.level > b.level end
        return a.level < b.level
    end
    if a.title ~= b.title then return a.title < b.title end
    return tostring(a.key) < tostring(b.key)
end

local function KeepEasy()
    if TrackerLocked() then return end
    local removed, kept = 0, 0
    local fallback = false
    local ok, err = pcall(function()
        local candidates = {}
        for _, q in ipairs(ReadWatches()) do
            if IsEasy(q) then
                kept = kept + 1
            else
                candidates[#candidates + 1] = q
            end
        end
        fallback = kept == 0 and #candidates > 0
        local keep = 0 -- candidates kept, from the front of the list
        if fallback then
            -- rank by the same level IsEasy judged; these records are this call's own copies
            for _, q in ipairs(candidates) do q.level = EffectiveLevel(q) end
            table.sort(candidates, function(a, b) return ComesBefore(a, b, "asc") end)
            keep = math.min(FALLBACK_KEEP, #candidates)
            kept = keep
        end
        for i = keep + 1, #candidates do Remove(candidates[i].key) end
        removed = #candidates - keep
    end)
    if not ok then
        Print("couldn't update the tracker: " .. tostring(err))
        return
    end
    if fallback then
        Print(("no green or grey quests tracked. Kept the %d lowest-level quest(s)."):format(kept))
    else
        Print(("untracked %d quest(s), kept %d green or grey."):format(removed, kept))
    end
end

local function ClearPause()
    passes, paused = 0, false
end

-- The watches and their sorted copy, or nil when they are already in order.
local function Unsorted()
    local list = ReadWatches()
    if #list < 2 then return end
    local sorted = { unpack(list) }
    table.sort(sorted, function(a, b) return ComesBefore(a, b, db.order) end)
    for i, q in ipairs(list) do
        if q ~= sorted[i] then return list, sorted end
    end
end

-- Re-adds the watches in sorted order. If the game drops any (e.g. a watch cap), puts
-- the original order back and pauses automatic sorting. Returns whether the sort held.
local function Apply(list, sorted)
    local before = WatchCount()
    local ok, err = pcall(function()
        for _, q in ipairs(list) do Remove(q.key) end
        for _, q in ipairs(sorted) do Add(q.key) end
    end)
    if not ok then
        Print("couldn't reorder the tracker: " .. tostring(err))
    end
    if WatchCount() < before then
        pcall(function()
            for _, q in ipairs(list) do Add(q.key) end
        end)
        if db.enabled then
            paused = true
            Print("the game wouldn't keep the sorted order; sorting paused until you toggle it.")
        else
            Print("the game wouldn't keep the sorted order; the old order is back.")
        end
        return false
    end
    return ok
end

local Schedule

-- Automatic sort, after quest events while sorting is on. Our own re-adds fire
-- QUEST_WATCH_LIST_CHANGED too, but always after Apply returns, and Schedule defers
-- to a timer anyway, so nothing here can re-enter a sort. The follow-up run sees
-- the list already in order and stops; MAX_PASSES stops it if the game keeps
-- undoing the order.
local function AutoSort()
    if not db.enabled then return end
    if InCombatLockdown() then
        EspiUtils.AfterCombat("questSort", Schedule)
        return
    end
    local list, sorted = Unsorted()
    if not list then
        ClearPause()
        return
    end
    if paused then return end
    -- Each pass's own watch events bring us back here; if the order never
    -- settles (the game refuses to keep it), stop instead of looping.
    passes = passes + 1
    if passes > MAX_PASSES then
        paused = true
        Print("the game keeps changing the tracker order back; sorting paused until you toggle it.")
        return
    end
    Apply(list, sorted)
end

-- One sort in the chosen direction, even with sorting off. Also clears a pause.
local function SortOnce()
    if TrackerLocked() then return end
    ClearPause()
    local list, sorted = Unsorted()
    if not list then
        Print("already in order.")
    elseif Apply(list, sorted) then
        Print("sorted, " .. ORDER_TEXT[db.order] .. ".")
    end
end

local RequestAutoSort = EspiUtils.Debounce(AutoSort)
function Schedule()
    if not db.enabled then return end
    RequestAutoSort()
end

-- Only automatic sorting listens; the Sort button and slash commands don't need events.
local EVENTS = { "QUEST_ACCEPTED", "QUEST_WATCH_LIST_CHANGED", "PLAYER_ENTERING_WORLD" }
local events = CreateFrame("Frame")
events:SetScript("OnEvent", Schedule)

-- Applies the settings: listens for quest events only while sorting is on, and
-- clears the pause so the next sort tries again.
local function Resume()
    for _, event in ipairs(EVENTS) do
        -- pcall: not every client has every event
        pcall(db.enabled and events.RegisterEvent or events.UnregisterEvent, events, event)
    end
    ClearPause()
    Schedule()
end

local function SetEnabled(on)
    db.enabled = on and true or false
    Resume()
    Print(db.enabled and "on: tracked quests sort by level." or "off: the tracker keeps its current order.")
end

-- order: "asc" (lowest level at the top) or "desc" (highest level at the top).
local function SetOrder(order)
    if not ORDER_TEXT[order] then return end
    db.order = order
    Resume()
    Print(ORDER_TEXT[order] .. "." .. (db.enabled and "" or " Sorting is off; turn it on to apply."))
end

local function Status()
    Print(("%s, %s.%s"):format(EspiUtils.OnOff(db.enabled), ORDER_TEXT[db.order],
        paused and " Paused: the game wouldn't keep the order; toggle sorting to try again." or ""))
end

-- A Sort button on the tracker header: left-click sorts once, right-click runs KeepEasy.
-- Added through EspiUtils.WhenFrame: the tracker may load after us, and frames are not
-- touched in combat.
local function GetTracker()
    return _G.ObjectiveTrackerFrame or _G.WatchFrame or _G.QuestWatchFrame
end

local function AttachTrackerButton(tracker)
    local parent = tracker.Header or _G.WatchFrameHeader or tracker
    local button = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    button:SetSize(44, 20)
    button:SetFrameLevel(parent:GetFrameLevel() + 5)
    button:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -32, -2)
    button:SetText("Sort")
    button:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    button:SetScript("OnClick", function(_, mouseButton)
        if mouseButton == "RightButton" then KeepEasy() else SortOnce() end
    end)
    EspiUtils.SetTooltip(button, function()
        return "Quest tracker",
            "Left-click to sort by level (" .. ORDER_TEXT[db.order] .. ").",
            "Right-click to keep green and grey quests, or the five lowest-level tracked quests if none qualify."
    end, "ANCHOR_LEFT")
end

function EspiUtils.InitializeQuestSort(settings)
    db = EspiUtils.SubTable(settings, "questSort")
    EspiUtils.ApplyDefaults(db, DEFAULTS, { valid = { order = function(v) return ORDER_TEXT[v] ~= nil end } })
    -- Retail's tracker is its own addon; classic's is part of FrameXML.
    EspiUtils.WhenFrame(GetTracker, "Blizzard_ObjectiveTracker", AttachTrackerButton, {
        combat = true,
        missing = function() Print("quest tracker not found, no Sort button. Use /espiutils quests sort.") end,
    })
    Resume()
end

EspiUtils.QuestSort = {
    GetSettings = function() return db end,
    SetEnabled = SetEnabled,
    SetOrder = SetOrder,
    KeepEasy = KeepEasy,
    SortOnce = SortOnce,
    ResetDefaults = function()
        EspiUtils.ApplyDefaults(db, DEFAULTS, { overwrite = true })
        Resume()
    end,
}

local ORDER_WORDS = { low = "asc", high = "desc" }

-- action is already lowercased by the /espiutils dispatcher.
function EspiUtils.HandleQuestSortCommand(action, value)
    value = value:lower()
    if EspiUtils.HandleToggleCommand(action, function() return db.enabled end, SetEnabled, Status) then
        return
    elseif action == "order" and value == "" then
        SetOrder(db.order == "desc" and "asc" or "desc")
    elseif action == "order" and ORDER_WORDS[value] then
        SetOrder(ORDER_WORDS[value])
    elseif action == "sort" then
        SortOnce()
    elseif action == "keepeasy" then
        KeepEasy()
    else
        Print("/espiutils quests [on | off | status | sort | keepeasy | order [low | high]] (no argument toggles sorting; sort: once, even when off; low/high: which level goes at the top)")
    end
end
