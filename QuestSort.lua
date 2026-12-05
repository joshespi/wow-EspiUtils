-- Sorts the tracked quests by quest level (lowest at the top by default, or
-- highest at the top) by re-adding the quest watches in that order; the stock
-- tracker lists quests in watch order. A manual sort first fills the tracker with
-- every quest in the log except dungeon and raid quests; KeepEasy tracks only the
-- green and grey quests in the log, dungeon and raid quests included.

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

local MODERN = CQ and CQ.GetNumQuestWatches and CQ.GetQuestIDForQuestWatchIndex
    and CQ.GetLogIndexForQuestID and CQ.GetInfo and CQ.GetNumQuestLogEntries

-- Quests as { key, level, title, questID }. key is the quest ID (or log index on
-- clients without quest IDs in the watch API); it is what Add/RemoveQuestWatch take.
local function ReadQuest(index)
    if MODERN then
        local info = CQ.GetInfo(index)
        if info and not info.isHeader and not info.isHidden and not info.isTask and not info.isBounty and info.questID then
            return { key = info.questID, questID = info.questID, level = info.level or 0, title = info.title or "" }
        end
    else
        local title, level, _, isHeader, _, _, _, questID = GetQuestLogTitle(index)
        if title and not isHeader then
            return { key = index, questID = questID, level = level or 0, title = title }
        end
    end
end

-- The tracked quests, in watch order.
local function ReadWatches()
    local list = {}
    if MODERN then
        for i = 1, CQ.GetNumQuestWatches() do
            local id = CQ.GetQuestIDForQuestWatchIndex(i)
            local index = id and CQ.GetLogIndexForQuestID(id)
            local q = index and ReadQuest(index)
            if q then list[#list + 1] = q end
        end
    elseif GetNumQuestWatches and GetQuestIndexForWatch and GetQuestLogTitle then
        for i = 1, GetNumQuestWatches() do
            list[#list + 1] = ReadQuest(GetQuestIndexForWatch(i))
        end
    end
    return list
end

-- Every quest in the log, tracked or not. Classic can't see quests under collapsed
-- headers, so tracked quests the log loop missed are added from watches.
local function ReadLog(watches)
    local list, seen = {}, {}
    local count = MODERN and CQ.GetNumQuestLogEntries()
        or (GetNumQuestLogEntries and GetQuestLogTitle and GetNumQuestLogEntries()) or 0
    for i = 1, count do
        local q = ReadQuest(i)
        if q then
            list[#list + 1] = q
            seen[q.key] = true
        end
    end
    for _, q in ipairs(watches) do
        if not seen[q.key] then list[#list + 1] = q end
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
    if MODERN and CQ.GetQuestDifficultyLevel then
        return CQ.GetQuestDifficultyLevel(q.questID) or q.level
    end
    return q.level
end

-- Green and grey quests are 3 or more levels below the player (yellow starts at -2).
local function IsEasy(q)
    local level = EffectiveLevel(q)
    return level > 0 and level - UnitLevel("player") <= -3
end

local GROUP_TAGS = {} -- quest tag IDs for dungeon (normal and heroic) and raid quests
do
    local tags = Enum and Enum.QuestTag or {}
    for _, id in ipairs({ tags.Dungeon or 81, tags.Heroic or 85, tags.Raid or 62, tags.Raid10 or 88, tags.Raid25 or 89 }) do
        GROUP_TAGS[id] = true
    end
end

local function IsDungeonQuest(q)
    if not q.questID then return false end
    local tagID
    if CQ and CQ.GetQuestTagInfo then
        local info = CQ.GetQuestTagInfo(q.questID)
        tagID = info and info.tagID
    elseif GetQuestTagInfo then
        tagID = GetQuestTagInfo(q.questID)
    end
    return GROUP_TAGS[tagID] == true
end

-- How many quests the tracker takes, where the client says.
local function WatchCap()
    local consts = Constants and Constants.QuestWatchConsts
    return consts and consts.MAX_QUEST_WATCHES or _G.MAX_WATCHABLE_QUESTS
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

local function ClearPause()
    passes, paused = 0, false
end

-- Whether two quest lists hold the same quests in the same order.
local function SameOrder(a, b)
    if #a ~= #b then return false end
    for i, q in ipairs(a) do
        if q.key ~= b[i].key then return false end
    end
    return true
end

-- Sorts quests in place in the chosen direction, first trimmed to at most limit;
-- the trim drops the highest levels whichever way they're shown.
local function Arrange(quests, limit)
    if limit and limit < #quests then
        table.sort(quests, function(a, b) return ComesBefore(a, b, "asc") end)
        for i = #quests, limit + 1, -1 do quests[i] = nil end
    end
    table.sort(quests, function(a, b) return ComesBefore(a, b, db.order) end)
end

-- The watches and their sorted copy, or nil when they are already in order.
local function Unsorted()
    local list = ReadWatches()
    if #list < 2 then return end
    local sorted = { unpack(list) }
    Arrange(sorted)
    if not SameOrder(list, sorted) then return list, sorted end
end

-- Watches outside list (hidden, task or bounty quests), which we never touch but
-- which take tracker slots.
local function OtherWatchCount(list)
    return WatchCount() - #list
end

-- Untracks the quests in from, then tracks the quests in to, in that order. Returns
-- how many of to the game took, and the error if a call failed partway.
local function Swap(from, to, others)
    local _, err = pcall(function()
        for _, q in ipairs(from) do Remove(q.key) end
        for _, q in ipairs(to) do Add(q.key) end
    end)
    return WatchCount() - others, err
end

-- Reorders the watches in list as sorted. If the game drops any (e.g. a watch cap),
-- puts the original watches back and pauses automatic sorting. Only AutoSort calls
-- this, so sorting is on whenever it runs.
local function Apply(list, sorted)
    local others = OtherWatchCount(list)
    local taken, err = Swap(list, sorted, others)
    if err then
        Print("couldn't reorder the tracker: " .. tostring(err))
    end
    if taken < #sorted then
        Swap(sorted, list, others)
        paused = true
        Print("the game wouldn't keep the sorted order; sorting paused until you toggle it.")
    end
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

-- The tracked quests, every quest in the log, and the log quests keep(q) accepts.
-- Prints and returns nil when the quest log can't be read.
local function ReadAll(keep)
    local ok, watches, log, kept = pcall(function()
        local watches = ReadWatches()
        local log, kept = ReadLog(watches), {}
        for _, q in ipairs(log) do
            if keep(q) then kept[#kept + 1] = q end
        end
        return watches, log, kept
    end)
    if ok then return watches, log, kept end
    Print("couldn't read the quest log: " .. tostring(watches))
end

-- Tracks exactly wanted, arranged, in place of watches. Keeps at most limit, and no
-- more than the tracker has room for; past either the highest levels are dropped.
-- Prints done (%d: how many) after a change. Quests the game won't track are left
-- out rather than undoing the rest.
local function TrackOnly(watches, wanted, done, limit)
    local others = OtherWatchCount(watches)
    local cap = WatchCap()
    if cap then
        cap = math.max(cap - others, 0)
        if cap == 0 then
            Print("no room in the tracker: other tracked quests fill it.")
            return
        end
        limit = math.min(limit or cap, cap)
    end
    Arrange(wanted, limit)
    if SameOrder(watches, wanted) then
        Print("already tracking those quests.")
        return
    end
    local taken, err = Swap(watches, wanted, others)
    if err then
        Print("couldn't update the tracker: " .. tostring(err))
    elseif taken < #wanted then
        Print(done:format(taken) .. (" The game wouldn't track the other %d."):format(#wanted - taken))
    else
        Print(done:format(taken))
    end
end

-- Tracks every quest in the log except dungeon and raid quests, sorted in the
-- chosen direction, even with sorting off. Also clears a pause.
local function SortOnce()
    if TrackerLocked() then return end
    ClearPause()
    local watches, _, wanted = ReadAll(function(q) return not IsDungeonQuest(q) end)
    if not watches then return end
    if #wanted == 0 then
        Print("no quests to track outside dungeons and raids.")
        return
    end
    TrackOnly(watches, wanted,
        "tracking %d quest(s), " .. ORDER_TEXT[db.order] .. ". Dungeon and raid quests left out.")
end

-- Tracks only the green and grey quests in the log, dungeon and raid quests included.
-- With none, tracks the five lowest-level quests in the log.
local function KeepEasy()
    if TrackerLocked() then return end
    local watches, log, easy = ReadAll(IsEasy)
    if not watches then return end
    if #easy > 0 then
        TrackOnly(watches, easy, "tracking %d green or grey quest(s).")
    elseif #log > 0 then
        -- rank by the same level IsEasy judged; these records are this call's own copies
        for _, q in ipairs(log) do q.level = EffectiveLevel(q) end
        TrackOnly(watches, log, "no green or grey quests in your log. Tracking the %d lowest-level quest(s).",
            FALLBACK_KEEP)
    else
        Print("no quests in your log.")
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
            "Left-click to track every quest in your log except dungeon and raid quests, sorted by level (" .. ORDER_TEXT[db.order] .. ").",
            "Right-click to track only green and grey quests, dungeon quests included, or the five lowest-level quests if none qualify."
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
        Print("/espiutils quests [on | off | status | sort | keepeasy | order [low | high]] (no argument toggles sorting; sort: track every quest except dungeon and raid quests, sorted once even when off; keepeasy: track only green and grey quests; low/high: which level goes at the top)")
    end
end
