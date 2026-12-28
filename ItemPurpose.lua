-- One line on item tooltips saying what the item is for: the quest that wants it, the player's
-- profession that uses it, or that it is a crafting material. The quest lookup and the label rules
-- are in ItemPurposeCore.lua; this file reads the game, runs the lookup in small batches after
-- login and adds the line. While the module is off, nothing is built and no tooltip is hooked.

local _, EspiUtils = ...

local Print = EspiUtils.Printer("Item Purpose", "c0a0ff")
local IsSecret = EspiUtils.IsSecret

local DEFAULTS = { enabled = false }
local BATCH_MS = 3
local MUTED = 0.7 -- grey level of the line

local NEEDS_QUESTIEDB = "Quest names need the separate QuestieDB addon (WoW Forever only). Questie itself isn't required. Without QuestieDB, only what the game itself knows is shown."
local UNSUPPORTED = "Not supported on this client: it has no way to add tooltip lines."

local db                 -- EspiUtilsDB.itemPurpose
local builder            -- the quest lookup, once started
local state              -- the lookup: nil (not started), "building", "ready" or "failed"
local ticking = false    -- a batch is scheduled
local hooked = false     -- a tooltip post call can't be removed, so it is added once
local lines = {}         -- itemID -> the line's text, or false for none
local broken = {}        -- itemID -> true once its labels raised an error; not asked again

local function Core()
    return EspiUtils.ItemPurposeCore
end

local function Supported()
    return TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall
        and Enum.TooltipDataType and Enum.TooltipDataType.Item and true or false
end

local function Forget()
    wipe(lines)
end

-- Quest lookup --------------------------------------------------------------------------

local Tick

local function Schedule()
    if ticking then return end
    ticking = true
    C_Timer.After(0, Tick)
end

-- One batch. Turned off, it stops where it is; turning the module back on carries on from there.
function Tick()
    ticking = false
    if not db.enabled or state ~= "building" then return end
    if InCombatLockdown() then
        ticking = true
        EspiUtils.AfterCombat("itemPurpose", Tick)
        return
    end
    local ok, finished = EspiUtils.SafeCall(builder.Step, BATCH_MS, debugprofilestop)
    if not ok then
        state = "failed"
    elseif finished then
        state = "ready"
        Forget()
    else
        Schedule()
    end
end

local function StartLookup()
    if not state then
        local lib = Core().Connect()
        if not lib then return end
        builder = Core().NewBuilder(lib)
        state = "building"
    end
    if state == "building" then Schedule() end
end

-- Labels ----------------------------------------------------------------------------------

local function InLog(questID)
    return C_QuestLog.IsOnQuest ~= nil and C_QuestLog.IsOnQuest(questID) == true
end

local function Completed(questID)
    return C_QuestLog.IsQuestFlaggedCompleted ~= nil and C_QuestLog.IsQuestFlaggedCompleted(questID) == true
end

-- Whether the game classes the item as a quest item and as a crafting reagent, then whether its
-- data has loaded (until then, the reagent answer may still change).
local function GameKnows(itemID)
    local _, _, _, _, _, classID = C_Item.GetItemInfoInstant(itemID)
    local name, _, _, _, _, _, _, _, _, _, _, _, _, _, _, _, isReagent = C_Item.GetItemInfo(itemID)
    if isReagent == nil then
        isReagent = classID ~= nil and classID == Enum.ItemClass.Tradegoods
    end
    return classID ~= nil and classID == Enum.ItemClass.Questitem, isReagent == true, name ~= nil
end

-- The line's text or false, then whether it can be remembered.
local function ReadLine(itemID)
    local isQuestItem, isReagent, loaded = GameKnows(itemID)
    local _, _, raceID = UnitRace("player")
    local materials = EspiUtils.Materials
    local labels = Core().Labels(itemID, {
        lib = Core().Connect(),
        index = state == "ready" and builder.index or nil,
        raceID = raceID,
        faction = UnitFactionGroup("player"),
        inLog = InLog,
        completed = Completed,
        isQuestItem = isQuestItem,
        profession = materials and materials.ProfessionUsing(itemID),
        isReagent = isReagent,
    })
    return #labels > 0 and table.concat(labels, "; "), loaded
end

local function LineFor(itemID)
    if broken[itemID] then return false end
    if lines[itemID] ~= nil then return lines[itemID] end
    local ok, line, loaded = EspiUtils.SafeCall(ReadLine, itemID)
    if not ok then
        broken[itemID] = true
        return false
    end
    if loaded then lines[itemID] = line end
    return line
end

local function OnTooltip(tooltip, data)
    if not db.enabled or not tooltip or IsSecret(data) or not data then return end
    if tooltip.IsForbidden and tooltip:IsForbidden() then return end
    local itemID = data.id
    if IsSecret(itemID) or not itemID then return end
    local line = LineFor(itemID)
    if line then tooltip:AddLine(line, MUTED, MUTED, MUTED, true) end
end

-- Settings --------------------------------------------------------------------------------

local events = CreateFrame("Frame")
events:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_ENTERING_WORLD" then
        StartLookup()
    else
        Forget()
    end
end)

-- QUEST_LOG_UPDATE also covers a quest whose completion shows only after QUEST_TURNED_IN.
local EVENTS = { "PLAYER_ENTERING_WORLD", "QUEST_ACCEPTED", "QUEST_REMOVED", "QUEST_TURNED_IN", "QUEST_LOG_UPDATE" }

local function Start()
    if not Supported() then return end
    if not hooked then
        hooked = true
        TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, OnTooltip)
    end
    Forget() -- nothing cleared it while the module was off
    EspiUtils.RegisterEvents(events, EVENTS)
    -- Before login finishes, PLAYER_ENTERING_WORLD starts it.
    if IsPlayerInWorld and IsPlayerInWorld() then StartLookup() end
end

local function SetEnabled(on)
    local was = db.enabled
    db.enabled = on and true or false
    if not db.enabled then
        events:UnregisterAllEvents()
        return
    end
    Start()
    if was then return end
    if not Supported() then
        Print(UNSUPPORTED)
    elseif not Core().Connect() then
        Print(NEEDS_QUESTIEDB)
    end
end

-- Where the quest names come from, for the settings page.
local function SourceText()
    if not Supported() then return UNSUPPORTED end
    if Core().Connect() then return "QuestieDB found: quest names are available." end
    return "QuestieDB not found. " .. NEEDS_QUESTIEDB
end

-- store: EspiUtilsDB.itemPurpose.
function EspiUtils.InitializeItemPurpose(store)
    assert(Core(), "ItemPurposeCore.lua didn't load")
    db = store
    EspiUtils.ApplyDefaults(db, DEFAULTS, { typed = true })
    if EspiUtils.Materials then EspiUtils.Materials.OnRecipesChanged(Forget) end
    if db.enabled then Start() end
end

local USAGE = "[on | off | status]"

EspiUtils.ItemPurpose = {
    Usage = USAGE,
    GetSettings = function() return db end,
    SetEnabled = SetEnabled,
    SourceText = SourceText,
    ResetDefaults = function() SetEnabled(DEFAULTS.enabled) end,
}

-- Chat ------------------------------------------------------------------------------------

local LOOKUP_TEXT = {
    building = "QuestieDB found, still reading its quests",
    ready = "QuestieDB found, quest names ready",
    failed = "reading QuestieDB failed, so no quest names until you /reload",
}

local function Status()
    if not Supported() then return Print(UNSUPPORTED) end
    local source = LOOKUP_TEXT[state] or (Core().Connect() and "QuestieDB found" or "QuestieDB not found")
    Print(("%s, %s."):format(EspiUtils.OnOff(db.enabled), source))
end

-- action is already lowercased by the /espiutils dispatcher.
function EspiUtils.HandleItemPurposeCommand(action)
    if action == "on" or action == "off" then
        SetEnabled(action == "on")
        Print(EspiUtils.OnOff(db.enabled) .. ".")
    elseif action == "" or action == "status" then
        Status()
    else
        Print("use /espiutils purpose " .. USAGE .. ".")
    end
end
