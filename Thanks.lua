-- Buff Thanks: does /thank at a stranger or party member who gives you a long buff. Off by default.

local _, EspiUtils = ...

local Print = EspiUtils.Printer("Buff Thanks", "ff9ec9")
local IsSecret, UnitKey = EspiUtils.IsSecret, EspiUtils.UnitKey

local DEFAULTS = { enabled = false }
local MIN_DURATION = 300  -- seconds a buff must last to earn a thank-you
local QUIET_TIME = 5      -- seconds after a loading screen in which buffs are ignored
local REPEAT_TIME = 300   -- seconds before the same player is thanked again
local SPACING = 3         -- seconds between two emotes
local MAX_QUEUE = 5
local CAST_RETRY = 1      -- seconds between tries while you are casting
local CAST_PATIENCE = 10  -- seconds of casting after which the thank-you is dropped

local PerformEmote = C_ChatInfo and C_ChatInfo.PerformEmote or DoEmote
local supported = C_UnitAuras ~= nil and PerformEmote ~= nil and UnitGUID ~= nil

-- Where a caster may be found again, besides the unit the aura named.
local UNITS = { "target", "mouseover", "focus" }
for i = 1, 4 do UNITS[#UNITS + 1] = "party" .. i end
for i = 1, 40 do UNITS[#UNITS + 1] = "nameplate" .. i end

local settings = {}       -- EspiUtils.InitializeThanks replaces it with the saved table
local quietUntil = 0
local queue = {}          -- in order: { guid, unit (may be nil), due, giveUp (once casting delayed it) }
local thanked = {}        -- guid -> when that player was last thanked
local lastSent = -SPACING
local waiting = false     -- whether a timer for the queue is running

local events = CreateFrame("Frame")

-- Players -----------------------------------------------------------------------------

-- The GUID of the player who cast the aura, and their unit when the aura names one. nil for
-- yourself, NPCs and pets, and when the game won't say.
local function Caster(aura)
    local unit, id = aura.sourceUnit, aura.auraInstanceID
    if IsSecret(unit) or IsSecret(id) then return nil end
    local guid = unit and UnitKey(unit)
    if not guid then
        unit = nil
        if not (id and C_UnitAuras.GetAuraCasterGUID) then return nil end
        local ok, found = pcall(C_UnitAuras.GetAuraCasterGUID, "player", id)
        if not ok or IsSecret(found) then return nil end
        guid = found
    end
    if type(guid) ~= "string" or not guid:find("^Player%-") then return nil end
    local own = UnitKey("player")
    if not own or guid == own then return nil end
    return guid, unit
end

-- Whether guid is in your raid, or may be because the game hides a member.
local function MaybeInRaid(guid)
    if not (IsInRaid and IsInRaid()) then return false end
    local count = GetNumGroupMembers and GetNumGroupMembers() or 0
    if count == 0 then return true end
    for i = 1, count do
        local member = UnitKey("raid" .. i)
        if not member or member == guid then return true end
    end
    return false
end

-- A unit that is this player right now, or nil. Tokens such as target move on to other players.
local function FindUnit(entry)
    if entry.unit and UnitKey(entry.unit) == entry.guid then return entry.unit end
    for _, unit in ipairs(UNITS) do
        if UnitKey(unit) == entry.guid then return unit end
    end
end

-- Your own state ----------------------------------------------------------------------

-- Whether fn says yes. A hidden answer counts as yes, a function this client lacks as no.
local function Says(fn, ...)
    if not fn then return false end
    local answer = fn(...)
    return IsSecret(answer) or (answer and true or false)
end

local function AurasHidden()
    return InCombatLockdown() or EspiUtils.AurasSecret()
end

local function Busy()
    return AurasHidden() or Says(UnitIsDeadOrGhost, "player") or Says(UnitIsAFK, "player")
        or Says(IsStealthed) or Says(UnitOnTaxi, "player")
end

local function Casting()
    return Says(UnitCastingInfo, "player") or Says(UnitChannelInfo, "player")
end

-- Queue -------------------------------------------------------------------------------

local function ReadyAt(entry)
    return math.max(entry.due, lastSent + SPACING)
end

local ProcessQueue

local function Schedule()
    if waiting or #queue == 0 then return end
    waiting = true
    C_Timer.After(math.max(ReadyAt(queue[1]) - GetTime(), 0.05), ProcessQueue)
end

-- Without a unit that is surely this player it sends nothing: an emote with no target, or with a
-- name the game can't place, could go to whoever you have targeted.
local function Thank(entry)
    if MaybeInRaid(entry.guid) then return end
    local unit = FindUnit(entry)
    if not unit then return end
    local ok, success = pcall(PerformEmote, "THANK", unit)
    -- DoEmote may return nothing, so only a plain false is a refusal.
    if not ok or (not IsSecret(success) and success == false) then return end
    local now = GetTime()
    lastSent = now
    for guid, at in pairs(thanked) do
        if now - at >= REPEAT_TIME then thanked[guid] = nil end
    end
    thanked[entry.guid] = now
end

function ProcessQueue()
    waiting = false
    local entry = queue[1]
    if not entry then return end
    local now = GetTime()
    if now < ReadyAt(entry) then
        -- A timer left over from a queue that was emptied.
        return Schedule()
    end
    if Busy() then
        queue = {}
        return
    end
    if Casting() then
        entry.giveUp = entry.giveUp or now + CAST_PATIENCE
        entry.due = now + CAST_RETRY
        if now >= entry.giveUp then table.remove(queue, 1) end
    else
        table.remove(queue, 1)
        Thank(entry)
    end
    Schedule()
end

local function Enqueue(guid, unit)
    if #queue >= MAX_QUEUE then return end
    for _, entry in ipairs(queue) do
        if entry.guid == guid then return end
    end
    local now = GetTime()
    if thanked[guid] and now - thanked[guid] < REPEAT_TIME then return end
    -- A short random wait looks less like a machine.
    queue[#queue + 1] = { guid = guid, unit = unit, due = now + 1 + math.random() }
    Schedule()
end

-- Events ------------------------------------------------------------------------------

local function IsLongBuff(aura)
    if IsSecret(aura) or type(aura) ~= "table" then return false end
    local helpful, duration = aura.isHelpful, aura.duration
    if IsSecret(helpful) or IsSecret(duration) then return false end
    return helpful and type(duration) == "number" and duration >= MIN_DURATION
end

-- Only addedAuras counts: a refreshed buff is listed as updated, and a full update lists the
-- buffs you already had.
local function OnAura(info)
    if AurasHidden() or GetTime() < quietUntil then return end
    if IsSecret(info) or not info then return end
    local full, added = info.isFullUpdate, info.addedAuras
    if IsSecret(full) or full or IsSecret(added) or not added then return end
    for _, aura in ipairs(added) do
        if IsLongBuff(aura) then
            local guid, unit = Caster(aura)
            if guid and not MaybeInRaid(guid) then Enqueue(guid, unit) end
        end
    end
end

events:SetScript("OnEvent", function(_, event, _, info)
    if event == "UNIT_AURA" then
        OnAura(info)
    elseif event == "PLAYER_REGEN_DISABLED" then
        queue = {} -- even when the fight ends before the emote is due
    elseif event == "PLAYER_ENTERING_WORLD" then
        queue = {}
        quietUntil = GetTime() + QUIET_TIME
    end
end)

-- Starts or stops listening, to match the setting.
local function Apply()
    if supported and settings.enabled then
        events:RegisterUnitEvent("UNIT_AURA", "player")
        events:RegisterEvent("PLAYER_REGEN_DISABLED")
    else
        events:UnregisterEvent("UNIT_AURA")
        events:UnregisterEvent("PLAYER_REGEN_DISABLED")
        queue = {}
    end
end

-- store: EspiUtilsAccountDB.thanks. Returns "unsupported" on a client without the functions it needs.
function EspiUtils.InitializeThanks(store)
    settings = store
    EspiUtils.ApplyDefaults(settings, DEFAULTS)
    if not supported then return "unsupported" end
    quietUntil = math.huge -- until the first PLAYER_ENTERING_WORLD
    -- Also while off, so that turning it on right after a loading screen still waits.
    events:RegisterEvent("PLAYER_ENTERING_WORLD")
    Apply()
end

-- API shared by the slash command and the options screen.
EspiUtils.Thanks = {
    Usage = "[on | off | status]",
    GetSettings = function() return settings end,
    SetEnabled = function(on)
        settings.enabled = on and true or false
        Apply()
    end,
    ResetDefaults = function()
        EspiUtils.ApplyDefaults(settings, DEFAULTS, { overwrite = true })
        Apply()
    end,
}

function EspiUtils.HandleThanksCommand(action)
    local api = EspiUtils.Thanks
    if action == "on" or action == "off" then
        api.SetEnabled(action == "on")
        Print("thanking players who buff you is " .. EspiUtils.OnOff(settings.enabled) .. ".")
    elseif action == "" or action == "status" then
        Print(("%s. When on, you /thank strangers and party members who give you a buff of 5 minutes or longer.")
            :format(EspiUtils.OnOff(settings.enabled)))
    else
        Print("use /espiutils thanks " .. api.Usage .. ".")
    end
end
