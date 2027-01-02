local _, EspiUtils = ...

-- Helpers shared by every module: chat output, tooltips, waiting for combat or a Blizzard
-- frame, secret values and bags. Loaded right after Util.lua: the other files use these at
-- load time.

-- note: optional text before the full stop (", for classes with tracked buffs").
function EspiUtils.PrintPreviewBlocked(note)
    EspiUtils.Print("Preview available while alive and out of combat" .. (note or "") .. ".")
end

function EspiUtils.Print(message)
    print("|cffefbd68Espi Utils|r " .. message)
end

-- A Print that tags each line with a colored module label.
function EspiUtils.Printer(label, color)
    local tag = ("|cff%s%s:|r "):format(color, label)
    return function(message)
        EspiUtils.Print(tag .. message)
    end
end

-- Runs fn(...); an error goes to the client's error handler instead of stopping the caller.
-- Returns false after an error, else true and fn's results. For calling out to other modules.
function EspiUtils.SafeCall(fn, ...)
    return xpcall(fn, geterrorhandler(), ...)
end

-- Registers each event on frame, skipping any this client doesn't have.
function EspiUtils.RegisterEvents(frame, events)
    for _, event in ipairs(events) do pcall(frame.RegisterEvent, frame, event) end
end

local WHITE = { 1, 1, 1 }

-- Tooltip on owner: title, then any further lines, all wrapped. No title: none.
-- A line is a string (white) or { text, r, g, b }.
function EspiUtils.ShowTooltip(owner, anchor, title, ...)
    if not title then return end
    GameTooltip:SetOwner(owner, anchor or "ANCHOR_RIGHT")
    GameTooltip:SetText(title, nil, nil, nil, nil, true)
    for i = 1, select("#", ...) do
        local line = select(i, ...)
        local text, color = line, WHITE
        if type(line) == "table" then text, color = line[1], { line[2], line[3], line[4] } end
        GameTooltip:AddLine(text, color[1], color[2], color[3], true)
    end
    GameTooltip:Show()
end

local function HideTooltip()
    GameTooltip:Hide()
end

-- Shows a tooltip while the mouse is over widget. content: a string, or a function run on
-- each hover that returns the title and further lines (nothing: no tooltip).
function EspiUtils.SetTooltip(widget, content, anchor)
    widget:SetScript("OnEnter", function(self)
        if type(content) == "function" then
            EspiUtils.ShowTooltip(self, anchor, content())
        else
            EspiUtils.ShowTooltip(self, anchor, content)
        end
    end)
    widget:SetScript("OnLeave", HideTooltip)
end

-- Runs fn now when out of combat; otherwise once combat ends. Queuing the same key again
-- replaces the earlier fn, so repeats collapse. An error in one doesn't stop the others.
local combatQueue = {}
local combatFrame = CreateFrame("Frame")
combatFrame:SetScript("OnEvent", function(self)
    self:UnregisterEvent("PLAYER_REGEN_ENABLED")
    local queue = combatQueue
    combatQueue = {}
    for _, fn in pairs(queue) do
        EspiUtils.SafeCall(fn)
    end
end)
function EspiUtils.AfterCombat(key, fn)
    if not InCombatLockdown() then
        fn()
        return
    end
    combatQueue[key] = fn
    combatFrame:RegisterEvent("PLAYER_REGEN_ENABLED")
end

local AddOnLoaded = C_AddOns and C_AddOns.IsAddOnLoaded or IsAddOnLoaded

-- False only for a name this client doesn't have (its frames are then part of FrameXML).
local function AddOnExists(name)
    if C_AddOns and C_AddOns.DoesAddOnExist then return C_AddOns.DoesAddOnExist(name) end
    local getInfo = C_AddOns and C_AddOns.GetAddOnInfo or GetAddOnInfo
    if not getInfo then return true end
    local _, _, _, _, reason = getInfo(name)
    return reason ~= "MISSING"
end

-- Runs fn once the addon called name has loaded; at once when it already has, when name is nil,
-- or when this client doesn't have it.
local function OnAddOnLoaded(name, fn)
    if not name or not AddOnExists(name) then return fn() end
    if EventUtil and EventUtil.ContinueOnAddOnLoaded then
        EventUtil.ContinueOnAddOnLoaded(name, fn)
        return
    end
    if AddOnLoaded(name) then return fn() end
    local waiter = CreateFrame("Frame")
    waiter:RegisterEvent("ADDON_LOADED")
    waiter:SetScript("OnEvent", function(self, _, loaded)
        if loaded == name then
            self:UnregisterAllEvents()
            fn()
        end
    end)
end

-- Runs fn(frame) once getFrame() returns a Blizzard frame: now if it already does, otherwise
-- after ownerAddon loads (nil: already loaded). opts.combat: also wait for the end of combat.
-- If the owner has loaded and there is still no frame, runs opts.missing() once (nil: stays silent).
function EspiUtils.WhenFrame(getFrame, ownerAddon, fn, opts)
    opts = opts or {}
    local function try()
        if opts.combat and InCombatLockdown() then
            EspiUtils.AfterCombat(try, try)
            return
        end
        local frame = getFrame()
        if frame then
            fn(frame)
        elseif opts.missing then
            opts.missing()
        end
    end
    if getFrame() then try() else OnAddOnLoaded(ownerAddon, try) end
end

-- Game state shared by several modules ------------------------------------------------

EspiUtils.PlayerClass = UnitClassBase and UnitClassBase("player") or select(2, UnitClass("player"))

-- Clients without secret values never hide them.
EspiUtils.IsSecret = issecretvalue or function() return false end

-- The unit's GUID; nil when it is missing or hidden.
function EspiUtils.UnitKey(unit)
    local guid = UnitGUID and UnitGUID(unit)
    if EspiUtils.IsSecret(guid) then return nil end
    return guid
end

-- True while the client hides aura data from addons.
function EspiUtils.AurasSecret()
    return C_Secrets and C_Secrets.ShouldAurasBeSecret and C_Secrets.ShouldAurasBeSecret() or false
end

-- The expiration time of the aura called name on unit (0 when it doesn't expire, false when it
-- is missing), then the aura. An expiration already in the past is returned as it is. Returns
-- nil, nil, true when the client would not tell us (secret values).
function EspiUtils.ReadAura(unit, name, filter)
    local aura = C_UnitAuras.GetAuraDataBySpellName(unit, name, filter)
    if EspiUtils.IsSecret(aura) then return nil, nil, true end
    if not aura then return false end
    local expiration = aura.expirationTime
    if EspiUtils.IsSecret(expiration) then return nil, nil, true end
    return expiration or 0, aura
end

-- Bags --------------------------------------------------------------------------------

-- The last bag ID that holds items: the reagent bag where it exists. Bags run from
-- BACKPACK_CONTAINER (0) to here.
EspiUtils.LAST_BAG = Enum.BagIndex and Enum.BagIndex.ReagentBag or NUM_TOTAL_BAG_FRAMES or NUM_BAG_FRAMES or 4

-- Slot count of a bag, for clients with and without C_Container. 0 for an unknown bag.
local rawNumSlots = C_Container and C_Container.GetContainerNumSlots
    or ContainerFrame_GetContainerNumSlots
    or GetContainerNumSlots
function EspiUtils.NumSlots(bag)
    return rawNumSlots and rawNumSlots(bag) or 0
end

-- Whether any left-hand line of a bag item's tooltip passes test(text). Returns nil when the
-- item's data hasn't loaded yet or a line is secret (worth asking again later), and nil, true when the tooltip API
-- is missing altogether.
function EspiUtils.BagTooltipMatches(bag, slot, test)
    if not (C_TooltipInfo and C_TooltipInfo.GetBagItem) then return nil, true end
    local data = C_TooltipInfo.GetBagItem(bag, slot)
    if not (data and data.lines and #data.lines > 0) then return nil end
    local unsure = false
    for _, line in ipairs(data.lines) do
        local text = line.leftText
        if EspiUtils.IsSecret(text) or (text and text == RETRIEVING_ITEM_INFO) then
            unsure = true
        elseif text and test(text) then
            return true
        end
    end
    if unsure then return nil end
    return false
end

-- Whether everything an item's tooltip shows has loaded. A tooltip can have its name before its
-- "Use:" text, which comes from the item's spell. Asks for what is missing. True where the client
-- can't say.
local function TooltipDataLoaded(itemID)
    if C_Item and C_Item.IsItemDataCachedByID and not C_Item.IsItemDataCachedByID(itemID) then
        if C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(itemID) end
        return false
    end
    if not (C_Item and C_Item.GetItemSpell and C_Spell and C_Spell.IsSpellDataCached) then return true end
    local _, spellID = C_Item.GetItemSpell(itemID)
    if not spellID or C_Spell.IsSpellDataCached(spellID) then return true end
    if C_Spell.RequestLoadSpellData then C_Spell.RequestLoadSpellData(spellID) end
    return false
end

-- Returns fn(bag, slot, itemID): BagTooltipMatches remembered per item, so each item's tooltip is
-- read once per session. nil while the item's data hasn't loaded (ask again later). withoutAPI: the
-- answer on clients without the tooltip API.
function EspiUtils.ItemTooltipTest(test, withoutAPI)
    local known = {} -- itemID -> bool
    return function(bag, slot, itemID)
        if known[itemID] == nil then
            local matches, noAPI = EspiUtils.BagTooltipMatches(bag, slot, test)
            if noAPI then return withoutAPI end
            -- A match is certain; no match only counts once the whole tooltip is there.
            if matches == false and not TooltipDataLoaded(itemID) then return nil end
            known[itemID] = matches
        end
        return known[itemID]
    end
end
