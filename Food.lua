local _, EspiUtils = ...

-- Food reminder: warns when Well Fed is missing or about to run out, as long as
-- the bags hold food that gives it. Waits while swimming or on a flight path.

local WELL_FED = 19705 -- Well Fed; matched by name, so every food version counts
local MAX_LEAD = 300
local FOOD_DEFAULTS = { enabled = true, hideResting = true, lead = 60 }

local IsSecret = EspiUtils.IsSecret
local wellFedName -- localized; nil until the spell data has loaded

-- Fallbacks are the raw IDs (Consumable = 0, Food & Drink = 5) for clients without these enums.
local FOOD_CLASS = Enum.ItemClass and Enum.ItemClass.Consumable or 0
local FOOD_SUBCLASS = Enum.ItemConsumableSubclass and Enum.ItemConsumableSubclass.Fooddrink or 5
-- Cached bag scan: nil until needed, and cleared when the bags change unless the food
-- it found (foodBag, foodSlot, foodItem) is still there.
local hasFood, foodBag, foodSlot, foodItem
-- itemID -> whether its tooltip mentions Well Fed. Kept across bag changes, so a
-- bag full of plain water is read once per session instead of on every loot.
local grantsByItem = {}

-- Plain food and water only give the "eating" buff. Only items whose tooltip
-- mentions Well Fed can satisfy the reminder.
local function WellFedName()
    wellFedName = wellFedName or C_Spell.GetSpellName(WELL_FED)
    return wellFedName
end

-- true/false, or nil while the item's tooltip hasn't loaded. Without the tooltip API any
-- food counts. Only called once WellFedName() is known (GetFoodState checks it).
local function GrantsWellFed(bag, slot)
    local needle = WellFedName():lower()
    local matches, noTooltips = EspiUtils.BagTooltipMatches(bag, slot, function(text)
        return text:lower():find(needle, 1, true) ~= nil
    end)
    return noTooltips or matches
end

-- Whether the food in a bag slot can give Well Fed, and whether that answer is certain.
local function SlotGrants(bag, slot, itemID)
    local grants = grantsByItem[itemID]
    if grants ~= nil then return grants, true end
    grants = GrantsWellFed(bag, slot)
    if grants == nil then return false, false end
    grantsByItem[itemID] = grants
    return grants, true
end

-- The first slot holding food that can give Well Fed (bag, slot, itemID), then whether
-- the scan was certain (false when an unloaded tooltip was skipped).
local function FindFood()
    local certain = true
    for bag = 0, EspiUtils.LAST_BAG do
        for slot = 1, EspiUtils.NumSlots(bag) do
            local itemID = C_Container.GetContainerItemID(bag, slot)
            if itemID then
                local _, _, _, _, _, classID, subClassID = C_Item.GetItemInfoInstant(itemID)
                if classID == FOOD_CLASS and subClassID == FOOD_SUBCLASS then
                    local grants, sure = SlotGrants(bag, slot, itemID)
                    certain = certain and sure
                    if grants then return bag, slot, itemID, certain end
                end
            end
        end
    end
    return nil, nil, nil, certain
end

-- True when the bags hold anything that could give the Well Fed buff.
local function HasFoodItem()
    if hasFood ~= nil then
        return hasFood
    end
    local bag, slot, itemID, certain = FindFood()
    -- only cache a certain answer; unloaded tooltip data gets re-checked next time
    if certain then
        hasFood, foodBag, foodSlot, foodItem = bag ~= nil, bag, slot, itemID
    end
    return bag ~= nil
end

-- A loot or vendor action only needs a rescan if the food found last time moved or went.
-- Returns whether it did (the cached answer was dropped).
local function BagsChanged()
    if hasFood and C_Container.GetContainerItemID(foodBag, foodSlot) == foodItem then return false end
    hasFood = nil
    return true
end

-- Return no state when the client cannot tell us whether Well Fed is active.
local function GetFoodState()
    -- Can't eat on a flight path.
    if UnitOnTaxi and UnitOnTaxi("player") then
        return
    end
    if EspiUtils.AurasSecret() or not WellFedName() then
        return
    end

    -- Match the localized name so the different Well Fed spell IDs all count.
    local aura = C_UnitAuras.GetAuraDataBySpellName("player", wellFedName, "HELPFUL")
    if IsSecret(aura) then
        return
    end
    if not aura then
        -- Nothing to eat: no reminder.
        return HasFoodItem() and "missing" or nil
    end

    local expiration = aura.expirationTime
    if IsSecret(expiration) then
        return
    end
    if not expiration or expiration == 0 then
        return "active"
    end

    local remaining = expiration - GetTime()
    if remaining <= 0 then
        return "missing"
    end
    return "active", remaining
end

-- Reminder ---------------------------------------------------------------------

local settings -- EspiUtilsDB.food
-- Without these APIs Well Fed can never be read, so the reminder stays off. Set at init.
local supported = false
local events = CreateFrame("Frame")
local auraTracked = false

-- UNIT_AURA only matters while the reminder is on and out of combat (the banner hides it then).
local function TrackAuras()
    local want = settings.enabled and not EspiUtils.Banner.InCombat()
    if want == auraTracked then return end
    auraTracked = want
    if want then
        events:RegisterUnitEvent("UNIT_AURA", "player")
    else
        events:UnregisterEvent("UNIT_AURA")
    end
end

-- Evaluates the food state for the shared reminder: text, icon (nil: the default) and delay.
local function Evaluate()
    local state, remaining = GetFoodState()
    -- remaining is always > 0 here, so a lead of 0 never shows the countdown.
    local due = state == "missing" or (remaining and remaining <= settings.lead)
    if not due then
        return nil, nil, remaining and remaining - settings.lead
    end
    -- Can't eat while swimming. Recheck only when the reminder is due.
    if IsSwimming and IsSwimming() then return nil, nil, 1 end
    if state == "missing" then
        return "Food buff missing", nil, 1 -- Check for entering water while the alert is up.
    end
    local text, delay = EspiUtils.FormatCountdown(remaining)
    return "Expires in " .. text, nil, delay
end

-- Food reminder API, shared by the slash command and the options screen.
local foodOptions = {
    key = "food", command = "food", label = "Food",
    title = "Well Fed", icon = "Interface\\Icons\\INV_Misc_Fork&Knife",
    defaults = FOOD_DEFAULTS, maxLead = MAX_LEAD,
    settings = function() return settings end,
    ready = function() return supported end,
    track = TrackAuras,
    evaluate = Evaluate,
}
EspiUtils.Food = EspiUtils.NewBuffReminderAPI(foodOptions)
local UpdateReminder = EspiUtils.Food.Update

function EspiUtils.HandleFoodCommand(action, value)
    EspiUtils.HandleBuffReminderCommand(foodOptions, action, value)
end

-- Events -----------------------------------------------------------------------

events:SetScript("OnEvent", function(self, event, arg1)
    if event == "ADDON_RESTRICTION_STATE_CHANGED" then
        EspiUtils.Food.OnRestrictionChanged()
    elseif event == "SPELL_DATA_LOAD_RESULT" then
        -- Only the Well Fed name is needed, and only once.
        if arg1 == WELL_FED then
            self:UnregisterEvent("SPELL_DATA_LOAD_RESULT")
            UpdateReminder()
        end
    elseif event == "BAG_UPDATE_DELAYED" then
        if BagsChanged() and IsPlayerInWorld() then UpdateReminder() end
    elseif event == "UNIT_AURA" then
        -- Aura events arrive in bursts; update once after they settle.
        EspiUtils.Food.RequestUpdate()
    else
        UpdateReminder()
    end
end)

-- store: EspiUtilsDB. SavedVariables can be hand-edited or corrupt: fall back to defaults.
function EspiUtils.InitializeFood(store)
    settings = EspiUtils.SubTable(store, "food")
    EspiUtils.ApplyDefaults(settings, FOOD_DEFAULTS, { valid = {
        lead = function(v) return EspiUtils.IsWholeInRange(v, 0, MAX_LEAD) end,
    } })

    supported = C_Spell and C_Spell.GetSpellName and C_UnitAuras and C_UnitAuras.GetAuraDataBySpellName and true or false
    if not supported then return end
    TrackAuras()
    -- PLAYER_ENTERING_WORLD and the other visibility events arrive through the banner's listener.
    for _, event in ipairs({ "PLAYER_UPDATE_RESTING", "ADDON_RESTRICTION_STATE_CHANGED",
        "SPELL_DATA_LOAD_RESULT", "BAG_UPDATE_DELAYED" }) do
        events:RegisterEvent(event)
    end
    -- Flight paths: GetFoodState stays quiet on a taxi. Not on every client.
    pcall(events.RegisterEvent, events, "PLAYER_CONTROL_LOST")
    pcall(events.RegisterEvent, events, "PLAYER_CONTROL_GAINED")
    if C_Spell and C_Spell.RequestLoadSpellData then
        C_Spell.RequestLoadSpellData(WELL_FED)
    end
    if IsPlayerInWorld() then UpdateReminder() end
end
