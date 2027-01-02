local _, EspiUtils = ...

-- Class rebuff reminder: warns when a buff your class maintains is missing or
-- about to run out. Buffs are matched by localized name, so every rank counts.

local MAX_LEAD = 600
local GROUP_RECHECK = 3 -- seconds until the group is checked again for members coming and going
local BLOCK_TIME = 600 -- seconds a buff the game refused on someone stays unreported there
local BOUNCE_WINDOW = 2 -- seconds after a cast in which a refusal is taken to be about it
local DEFAULTS = { enabled = true, hideResting = true, lead = 120 }

-- Each entry is one buff; ids lists the spells that all count as it (the base
-- spell plus its group version).
-- target "self": only the player is checked.
-- target "group": the player and nearby group members; a missing buff is reported.
-- manaOnly: group members without a mana bar (warriors, rogues) are not checked.
-- mine: only auras you cast are watched, and only an expiring one is reported (a
--       Paladin blessing you gave). Nothing is reported once it has gone.
-- ranks: higher ranks of the first spell, for one the player stops knowing when the next rank
--       replaces it (rage abilities; mana spells keep every rank). Only used to tell it is known.
-- Spell IDs are rank 1 / the base spell; verify them on the client in use.
local CLASS_BUFFS = {
    PRIEST = {
        { target = "group", ids = { 1243, 21562 } },               -- Power Word: Fortitude, Prayer of Fortitude
        { target = "self", ids = { 588 } },                         -- Inner Fire
    },
    MAGE = {
        { target = "group", manaOnly = true, ids = { 1459, 23028 } }, -- Arcane Intellect, Arcane Brilliance
        { target = "self", ids = { 168, 7302, 6117 } },            -- Frost Armor, Ice Armor, Mage Armor
    },
    DRUID = {
        { target = "group", ids = { 1126, 21849 } },               -- Mark of the Wild, Gift of the Wild
        { target = "self", ids = { 467 } },                         -- Thorns (often cast on the tank instead)
    },
    WARRIOR = {
        { target = "self", ids = { 6673 },                          -- Battle Shout
            ranks = { 5242, 6192, 11549, 11550, 11551, 25289 } },
    },
    PALADIN = {
        { target = "group", mine = true, ids = { 19740, 25782 } }, -- Blessing of Might, Greater
        { target = "group", mine = true, ids = { 19742, 25894 } }, -- Blessing of Wisdom, Greater
        { target = "group", mine = true, ids = { 20217, 25898 } }, -- Blessing of Kings, Greater
        { target = "group", mine = true, ids = { 1038, 25895 } },  -- Blessing of Salvation, Greater
        { target = "group", mine = true, ids = { 20911, 25899 } }, -- Blessing of Sanctuary, Greater
    },
}

local IsSecret = EspiUtils.IsSecret

local DEFAULT_ICON = "Interface\\Icons\\Spell_Holy_WordFortitude"
local events = CreateFrame("Frame")
local settings
local buffs -- this class's entries; nil when the class has none
local rosterDirty = false
local trackedIds = {} -- spell IDs of this class's buffs

-- Aura cache -------------------------------------------------------------------------

-- cache[unit][entry]: the tracked aura's expiration time (0 when it doesn't expire) or false
-- when it is missing. A unit with no cache table is read again on the next scan.
-- seen[unit]: the auraInstanceIDs found there, so a removal event can be matched.
-- version[unit][entry]: the name of the spell found there.
local cache, seen, version = {}, {}, {}
local trackedNames -- trackedNames[name]: the entry that name belongs to; nil until built

local function ForgetAuras(unit)
    if unit then
        cache[unit], seen[unit], version[unit] = nil, nil, nil
    else
        wipe(cache)
        wipe(seen)
        wipe(version)
    end
end

-- Group ----------------------------------------------------------------------------

local PLAYER_ONLY = { "player" }
local RAID_UNITS, PARTY_UNITS = {}, {}
for i = 1, 40 do RAID_UNITS[i] = "raid" .. i end
for i = 1, 4 do PARTY_UNITS[i] = "party" .. i end

local groupUnits = PLAYER_ONLY -- the player plus group members, rebuilt on roster changes
local groupSet = { player = true }

-- Whether this class buffs others. When it only buffs itself (warrior), other members' auras
-- can't change the result, so they stay out of groupSet and their events are ignored.
local function BuffsGroup()
    for _, entry in ipairs(buffs) do
        if entry.target == "group" then return true end
    end
    return false
end

local function RebuildGroup()
    local units = { "player" }
    local buffsGroup = BuffsGroup()
    if buffsGroup and IsInRaid and IsInRaid() then
        for i = 1, GetNumGroupMembers() do
            local unit = RAID_UNITS[i]
            if unit and UnitExists(unit) and not UnitIsUnit(unit, "player") then
                units[#units + 1] = unit
            end
        end
    elseif buffsGroup and IsInGroup and IsInGroup() then
        for _, unit in ipairs(PARTY_UNITS) do
            if UnitExists(unit) then units[#units + 1] = unit end
        end
    end
    groupUnits = units
    groupSet = {}
    for _, unit in ipairs(units) do groupSet[unit] = true end
    ForgetAuras() -- unit tokens may now point at other players
end

-- Group members we can expect to buff: connected, alive, near enough to be seen. A range the
-- client keeps secret counts as in range.
local function Reachable(unit)
    if unit == "player" then return true end
    if not (UnitIsConnected(unit) and not UnitIsDeadOrGhost(unit) and UnitIsVisible(unit)) then
        return false
    end
    if UnitInRange then
        local inRange, checked = UnitInRange(unit)
        if not IsSecret(inRange) and not IsSecret(checked) and checked and not inRange then return false end
    end
    return true
end

-- Scratch lists, refilled on every scan.
local reachableList, manaList = {}, {}

-- By mana pool, not the power bar shown: a druid in a form still has mana.
local function HasMana(unit)
    local max = UnitPowerMax and UnitPowerMax(unit, 0)
    if max and not IsSecret(max) then return max > 0 end
    return UnitPowerType(unit) == 0
end

local function ManaUnits(list)
    wipe(manaList)
    for _, unit in ipairs(list) do
        if HasMana(unit) then manaList[#manaList + 1] = unit end
    end
    return manaList
end

-- The unit's cache table, created (with its seen and version tables) on first use.
local function UnitCache(unit)
    local unitCache = cache[unit]
    if not unitCache then
        unitCache = {}
        cache[unit], seen[unit], version[unit] = unitCache, {}, {}
    end
    return unitCache
end

-- The unreachable aren't scanned, and their auras may change unseen: drop them so they are
-- read again once back in range.
local function ReachableUnits()
    wipe(reachableList)
    for _, unit in ipairs(groupUnits) do
        if Reachable(unit) then
            reachableList[#reachableList + 1] = unit
            -- A cache table, even empty, lets AuraEventMatters skip the unit's other auras.
            UnitCache(unit)
        else
            ForgetAuras(unit)
        end
    end
    return reachableList
end

-- Buffs ------------------------------------------------------------------------

local function Known(id)
    if C_SpellBook and C_SpellBook.IsSpellKnown and C_SpellBook.IsSpellKnown(id) then return true end
    if IsPlayerSpell and IsPlayerSpell(id) then return true end
    if IsSpellKnown and IsSpellKnown(id) then return true end
    return false
end

-- Whether the player knows the entry's spell at index i of ids, in any rank.
local function EntryKnown(entry, i)
    if Known(entry.ids[i]) then return true end
    if i == 1 and entry.ranks then
        for _, id in ipairs(entry.ranks) do
            if Known(id) then return true end
        end
    end
    return false
end

-- Localized names of an entry's spells, the ones the player knows first: another caster's
-- version counts too. None when the player knows none of them. Cached until the spellbook or
-- spell data changes.
local function EntryNames(entry)
    if entry.names then return entry.names end
    local names, others = {}, {}
    for i, id in ipairs(entry.ids) do
        local name = C_Spell.GetSpellName(id)
        if name and EntryKnown(entry, i) then
            names[#names + 1] = name
            entry.iconId = entry.iconId or id
        elseif name then
            others[#others + 1] = name
        end
    end
    entry.known = #names -- how many of names, from the first, the player can cast
    if #names > 0 then
        for _, name in ipairs(others) do names[#names + 1] = name end
    end
    entry.names = names
    return names
end

local function ForgetNames()
    if not buffs then return end
    for _, entry in ipairs(buffs) do entry.names, entry.known, entry.iconId, entry.texture = nil, nil, nil, nil end
    trackedNames = nil
    ForgetAuras()
end

local function TrackedNames()
    if not trackedNames then
        trackedNames = {}
        for _, entry in ipairs(buffs) do
            for _, name in ipairs(EntryNames(entry)) do trackedNames[name] = entry end
        end
    end
    return trackedNames
end

-- EspiUtils.ReadAura for the first of names found on unit, then that name; false when none is.
local function FindAura(unit, names, filter)
    for _, name in ipairs(names) do
        local expiration, aura, secret = EspiUtils.ReadAura(unit, name, filter)
        if expiration or secret then return expiration, aura, secret, name end
    end
    return false
end

-- The entry's cached expiration on unit (see cache), reading the aura when not cached.
-- A second return of true means the client would not tell us.
local function EntryExpiration(unit, entry, names)
    local unitCache = UnitCache(unit)
    local expiration = unitCache[entry]
    if expiration ~= nil then return expiration end
    local aura, secret, name
    expiration, aura, secret, name = FindAura(unit, names, entry.mine and "HELPFUL|PLAYER" or "HELPFUL")
    if secret then return nil, true end
    if aura then
        local id = aura.auraInstanceID
        if id and not IsSecret(id) then seen[unit][id] = true else seen[unit].any = true end
    end
    unitCache[entry] = expiration
    version[unit][entry] = name
    if name and unit == "player" then entry.lastSeen = name end -- outlives the aura and the cache
    return expiration
end

local function SeenAny(unitSeen, ids)
    if not ids or #ids == 0 then return false end
    if unitSeen.any then return true end
    for _, id in ipairs(ids) do
        if IsSecret(id) or unitSeen[id] then return true end
    end
    return false
end

-- Whether the client hides any part of a UNIT_AURA payload. Testing or reading a hidden value is an error.
local function PayloadHidden(info)
    return IsSecret(info) or info and (IsSecret(info.isFullUpdate) or IsSecret(info.addedAuras)
        or IsSecret(info.updatedAuraInstanceIDs) or IsSecret(info.removedAuraInstanceIDs))
end

-- Whether a UNIT_AURA payload can touch a tracked buff on unit. Without one (older clients),
-- or when a field is hidden, every event counts.
local function AuraEventMatters(unit, info)
    -- A member with no cache is out of reach (GROUP_RECHECK looks again) or due a scan already.
    if unit ~= "player" and not cache[unit] then return false end
    if PayloadHidden(info) or not info or info.isFullUpdate or not cache[unit] then return true end
    if info.addedAuras then
        local names = TrackedNames()
        for _, aura in ipairs(info.addedAuras) do
            if IsSecret(aura) then return true end
            local name = aura.name
            if IsSecret(name) or names[name] then return true end
        end
    end
    return SeenAny(seen[unit], info.updatedAuraInstanceIDs) or SeenAny(seen[unit], info.removedAuraInstanceIDs)
end

-- Refused casts ---------------------------------------------------------------------

-- A stronger buff of another name (a Scroll of Intellect over a low rank of Arcane Intellect)
-- makes the game refuse ours: "A more powerful spell is already active". No API tells beforehand,
-- so the refusal itself silences that buff on that player for BLOCK_TIME.
-- entry.blocked[guid]: when entry may be reported on that player again.
local sent -- the last spell sent, when it was a tracked buff on you or a group member: { entry, guid, time }

-- The unit's GUID; nil when it is missing or hidden.
local function UnitKey(unit)
    local guid = UnitGUID and UnitGUID(unit)
    if IsSecret(guid) then return nil end
    return guid
end

-- Seconds until entry may be reported on unit again; nil when it isn't blocked.
local function BlockedFor(unit, entry)
    local guid = entry.blocked and UnitKey(unit)
    local untilTime = guid and entry.blocked[guid]
    if untilTime and untilTime > GetTime() then return untilTime - GetTime() end
end

-- The group unit a cast's target name ("Bob" or "Bob-Realm") stands for; nil when a bare name
-- fits members from different realms.
local function UnitByName(target)
    local found, ambiguous
    for _, unit in ipairs(groupUnits) do
        local name, realm = UnitName(unit)
        if name and not IsSecret(name) and not IsSecret(realm) then
            if realm and target == name .. "-" .. realm then return unit end
            if target == name then
                ambiguous = found ~= nil
                found = found or unit
            end
        end
    end
    if not ambiguous then return found end
end

local function OnSpellSent(target, spellID)
    sent = nil
    if IsSecret(target) or IsSecret(spellID) or not spellID then return end
    local spell = C_Spell.GetSpellName(spellID)
    if not spell or IsSecret(spell) then return end
    local entry = TrackedNames()[spell]
    if not entry then return end
    local unit
    if target and target ~= "" then
        unit = UnitByName(target) -- also for self buffs: Thorns may be cast on the tank
    elseif entry.target == "self" then
        unit = "player" -- a self buff's cast may come without a target name
    end
    local guid = unit and UnitKey(unit)
    if guid then sent = { entry = entry, guid = guid, time = GetTime() } end
end

-- Returns whether the error was the game refusing the tracked buff just cast.
local function OnErrorMessage(message)
    if not sent or IsSecret(message) or not message or message ~= SPELL_FAILED_AURA_BOUNCED then return false end
    local cast = sent
    sent = nil
    if GetTime() - cast.time > BOUNCE_WINDOW then return false end
    local entry = cast.entry
    entry.blocked = entry.blocked or {}
    entry.blocked[cast.guid] = GetTime() + BLOCK_TIME
    return true
end

-- The shorter of two waits; current may be nil.
local function Sooner(current, wait)
    return math.min(current or wait, wait)
end

-- Returns state, entry, unit, remaining, nextCheck. state is "missing" for a buff that has
-- gone or "expiring" for the one with the least time left (remaining) within lead; entry
-- is that buff and unit the one it is on or missing from. nextCheck is how long until the
-- next buff comes within lead. No event says when a member comes into reach or leaves it, so
-- it is at most GROUP_RECHECK in a group.
-- state is nil when all is well or the client won't say.
local function GetRebuffState(lead)
    if EspiUtils.AurasSecret() then return end

    local reachable
    local recheck -- GROUP_RECHECK once a group buff is checked in a group
    local bestRemaining, nextCheck, bestEntry, bestUnit
    for _, entry in ipairs(buffs) do
        local names = EntryNames(entry)
        -- An entry whose spells the player doesn't know has no names: nothing to scan.
        if #names > 0 then
            local units = PLAYER_ONLY
            if entry.target == "group" then
                if not reachable then
                    reachable = ReachableUnits()
                    if #groupUnits > 1 then recheck = GROUP_RECHECK end
                end
                units = entry.manaOnly and ManaUnits(reachable) or reachable
            end
            for _, unit in ipairs(units) do
                local expiration, secret = EntryExpiration(unit, entry, names)
                if secret then return end
                local blockedFor = BlockedFor(unit, entry)
                if blockedFor then
                    nextCheck = Sooner(nextCheck, blockedFor)
                elseif expiration then
                    local remaining = expiration > 0 and expiration - GetTime() or 0
                    if remaining > lead then
                        nextCheck = Sooner(nextCheck, remaining - lead)
                    elseif remaining > 0 and (not bestRemaining or remaining < bestRemaining) then
                        bestRemaining, bestEntry, bestUnit = remaining, entry, unit
                    end
                elseif not entry.mine then
                    return "missing", entry, unit, nil, recheck
                end
            end
        end
    end
    if recheck then nextCheck = Sooner(nextCheck, recheck) end
    if bestEntry then return "expiring", bestEntry, bestUnit, bestRemaining, nextCheck end
    return nil, nil, nil, nil, nextCheck
end

-- Display ------------------------------------------------------------------------

-- " on <name>" for a group member, "" for you or when the client hides the name.
local function OnWhom(unit)
    if not unit or UnitIsUnit(unit, "player") then return "" end
    local name = UnitName(unit)
    if not name or IsSecret(name) then return "" end
    return " on " .. name
end

-- UNIT_AURA only matters while the reminder is on and out of combat. Solo and in a party it
-- is registered for the player and party units only; a raid needs the global event, filtered
-- by groupSet. A class that buffs only itself never needs it. auraMode: "party", "raid" or
-- nil (not registered).
local AURA_UNITS = { { "player", "party1" }, { "party2", "party3" }, { "party4" } }
local auraFrames = {}
local auraMode

local function TrackAuras()
    local mode
    if settings.enabled and not EspiUtils.Banner.InCombat() then
        mode = IsInRaid and IsInRaid() and BuffsGroup() and "raid" or "party"
    end
    if mode == auraMode then return end
    auraMode = mode
    ForgetAuras() -- events were missed while unregistered, or come from other units now
    if mode == "raid" then events:RegisterEvent("UNIT_AURA") else events:UnregisterEvent("UNIT_AURA") end
    for i, frame in ipairs(auraFrames) do
        if mode == "party" then
            frame:RegisterUnitEvent("UNIT_AURA", unpack(AURA_UNITS[i]))
        else
            frame:UnregisterEvent("UNIT_AURA")
        end
    end
end

-- The entry's spell texture, cached with its names so countdown ticks don't look it up again.
local function EntryTexture(entry)
    if not entry.texture and entry.iconId and C_Spell.GetSpellTexture then
        entry.texture = C_Spell.GetSpellTexture(entry.iconId)
    end
    return entry.texture
end

-- The spell a click casts for entry on unit, by name: the client then casts the highest rank the
-- player knows, where the IDs above are rank 1. A blessing is recast as the version on the unit,
-- and a self buff with several versions (mage armors) as the one last seen on the player, else
-- the last known one. Otherwise the first known: the single-target spell comes before the group one.
local function SpellToCast(entry, unit)
    local names = entry.names
    local found
    if entry.mine then
        found = version[unit] and version[unit][entry]
    elseif entry.target == "self" then
        found = entry.lastSeen
    end
    for i = 1, entry.known do
        if names[i] == found then return found end
    end
    return names[entry.target == "self" and entry.known or 1]
end

-- What a click on the alert does. A group member needs a GUID, so the click can tell when the unit
-- token has passed to someone else; without one there is no action.
local function CastAction(entry, unit)
    local spell = SpellToCast(entry, unit)
    if unit == "player" then
        return { type = "spell", spell = spell, unit = unit, label = "cast " .. spell .. " on yourself" }
    end
    local guid = UnitKey(unit)
    if not guid then return nil end
    local whom = OnWhom(unit)
    return { type = "spell", spell = spell, unit = unit, guid = guid,
        label = "cast " .. spell .. (whom ~= "" and whom or " on a group member") }
end

-- Evaluates the rebuff state for the shared reminder: text, icon (the shown buff's spell), delay and action.
local function Evaluate()
    local state, entry, unit, remaining, nextCheck = GetRebuffState(settings.lead)
    local name = entry and entry.names[1]
    local icon = entry and EntryTexture(entry)
    if state == "missing" then
        return ("%s missing%s"):format(name, OnWhom(unit)), icon, nextCheck, CastAction(entry, unit)
    elseif state == "expiring" then
        local text, delay = EspiUtils.FormatCountdown(remaining) -- ticks once a second
        return ("%s%s expires in %s"):format(name, OnWhom(unit), text), icon, delay, CastAction(entry, unit)
    end
    -- Aura and roster events cover the other changes.
    return nil, nil, nextCheck
end

-- API, shared by the slash command and the options screen ---------------------------

local function HasBuffs() return buffs ~= nil end

local rebuffOptions = {
    key = "rebuff", command = "rebuff", label = "Rebuff",
    title = "Rebuff", icon = DEFAULT_ICON,
    defaults = DEFAULTS, maxLead = MAX_LEAD,
    settings = function() return settings end,
    ready = HasBuffs,
    track = TrackAuras,
    evaluate = Evaluate,
    previewNote = ", for classes with tracked buffs",
    statusExtra = function() return buffs and "" or " No buffs are tracked for this class." end,
}
EspiUtils.Rebuff = EspiUtils.NewBuffReminderAPI(rebuffOptions)
EspiUtils.Rebuff.HasBuffs = HasBuffs
local UpdateReminder = EspiUtils.Rebuff.Update

function EspiUtils.HandleRebuffCommand(action, value)
    EspiUtils.HandleBuffReminderCommand(rebuffOptions, action, value)
end

-- Events -------------------------------------------------------------------------

local function OnSettled()
    -- Roster events come in bursts: rebuild the group once, here.
    if rosterDirty then
        rosterDirty = false
        RebuildGroup()
    end
    UpdateReminder()
end

-- Event bursts update once after they settle.
local Schedule = EspiUtils.Debounce(OnSettled, 0.2)

-- Remembers this class's spell IDs and asks the client to load their names.
local function TrackSpells()
    for _, entry in ipairs(buffs) do
        for _, id in ipairs(entry.ids) do
            trackedIds[id] = true
            if C_Spell.RequestLoadSpellData then C_Spell.RequestLoadSpellData(id) end
        end
    end
end

-- SPELL_DATA_LOAD_RESULT fires for every spell any addon loads: listen only while one of
-- ours still has no name.
local function WatchSpellData()
    for id in pairs(trackedIds) do
        if not C_Spell.GetSpellName(id) then
            events:RegisterEvent("SPELL_DATA_LOAD_RESULT")
            return
        end
    end
    events:UnregisterEvent("SPELL_DATA_LOAD_RESULT")
end

-- Only the player and group members matter; in a raid the rest of the world is noise. An
-- event that can change a tracked buff drops that unit's cache, so only it is read again.
local function OnAura(_, _, unit, info)
    if groupSet[unit] and AuraEventMatters(unit, info) then
        ForgetAuras(unit)
        Schedule()
    end
end

-- store: EspiUtilsDB.rebuff.
function EspiUtils.InitializeRebuff(store)
    settings = store
    if not EspiUtils.Rebuff.Load(store) then return "unsupported" end
    buffs = CLASS_BUFFS[EspiUtils.PlayerClass]
    if not buffs then return end -- a class without tracked buffs: the module still runs and says so

    for i = 1, #AURA_UNITS do
        auraFrames[i] = CreateFrame("Frame")
        auraFrames[i]:SetScript("OnEvent", OnAura)
    end
    RebuildGroup()
    TrackSpells()
    WatchSpellData()
    EspiUtils.Rebuff.Start(events, { "GROUP_ROSTER_UPDATE", "SPELLS_CHANGED",
        "ADDON_RESTRICTION_STATE_CHANGED", "PLAYER_UPDATE_RESTING", "UNIT_SPELLCAST_SENT", "UI_ERROR_MESSAGE" })
end

events:SetScript("OnEvent", function(self, event, arg1, arg2, _, arg4)
    if event == "UNIT_AURA" then
        OnAura(self, event, arg1, arg2)
    elseif event == "GROUP_ROSTER_UPDATE" then
        rosterDirty = true
        Schedule()
    elseif event == "SPELLS_CHANGED" then
        ForgetNames()
        WatchSpellData()
        Schedule()
    elseif event == "SPELL_DATA_LOAD_RESULT" then
        if trackedIds[arg1] then -- the spell ID
            ForgetNames()
            WatchSpellData()
            Schedule()
        end
    elseif event == "ADDON_RESTRICTION_STATE_CHANGED" then
        ForgetAuras()
        EspiUtils.Rebuff.OnRestrictionChanged()
    elseif event == "PLAYER_UPDATE_RESTING" then
        UpdateReminder()
    elseif event == "UNIT_SPELLCAST_SENT" then
        if arg1 == "player" then OnSpellSent(arg2, arg4) end -- unit, target name, cast GUID, spell ID
    elseif event == "UI_ERROR_MESSAGE" then
        if OnErrorMessage(arg2) then Schedule() end -- error type, message
    end
end)
