local _, EspiUtils = ...

-- Food reminder: warns when Well Fed is missing or about to run out, as long as
-- the bags hold food that gives it. Waits while swimming or on a flight path.

local WELL_FED = 19705 -- Well Fed; matched by name, so every food version counts
local MAX_LEAD = 300
local UNSURE_RECHECK = 1 -- seconds until the bags are read again while a food's data hasn't loaded
local FOOD_DEFAULTS = { enabled = true, hideResting = true, lead = 60 }

local wellFedName -- localized; nil until the spell data has loaded

-- Fallbacks are the raw IDs (Consumable = 0, Food & Drink = 5) for clients without these enums.
local FOOD_CLASS = Enum.ItemClass and Enum.ItemClass.Consumable or 0
local FOOD_SUBCLASS = Enum.ItemConsumableSubclass and Enum.ItemConsumableSubclass.Fooddrink or 5
-- Cached bag scan: nil until needed, false when there is no food, else the food it found,
-- { bag, slot, itemID }. Cleared when the bags change unless that food is still there.
local food

local function WellFedName()
    wellFedName = wellFedName or C_Spell.GetSpellName(WELL_FED)
    return wellFedName
end

-- Whether a food item can give Well Fed; nil while its tooltip hasn't loaded. Plain food and water
-- only give the "eating" buff, so the tooltip has to mention Well Fed. Without the tooltip API any
-- food counts. Only called once WellFedName() is known (GetFoodState checks it).
local GrantsWellFed = EspiUtils.ItemTooltipTest(function(text)
    return text:lower():find(WellFedName():lower(), 1, true) ~= nil
end, true)

local levelReached = 0 -- from PLAYER_LEVEL_UP: UnitLevel can still give the old level then

-- Whether the player's level is high enough to eat the item; nil while its data hasn't loaded.
-- Without the item info API any food counts.
local function HighEnough(itemID)
    if not (C_Item.GetItemInfo and UnitLevel) then return true end
    local name, _, _, _, required = C_Item.GetItemInfo(itemID)
    if not name then return nil end
    return (required or 0) <= math.max(UnitLevel("player"), levelReached)
end

-- The first slot holding food that can give Well Fed and that the player can eat (bag, slot,
-- itemID), then whether the scan was certain (false when food that hasn't loaded was skipped).
local function FindFood()
    local certain = true
    for bag = 0, EspiUtils.LAST_BAG do
        for slot = 1, EspiUtils.NumSlots(bag) do
            local itemID = C_Container.GetContainerItemID(bag, slot)
            if itemID then
                local _, _, _, _, _, classID, subClassID = C_Item.GetItemInfoInstant(itemID)
                if classID == FOOD_CLASS and subClassID == FOOD_SUBCLASS then
                    local usable = GrantsWellFed(bag, slot, itemID)
                    if usable then usable = HighEnough(itemID) end
                    certain = certain and usable ~= nil
                    if usable then return bag, slot, itemID, certain end
                end
            end
        end
    end
    return nil, nil, nil, certain
end

-- True when the bags hold anything that could give the player the Well Fed buff.
local function HasFoodItem()
    if food ~= nil then return food ~= false end
    local bag, slot, itemID, certain = FindFood()
    -- "no food" is only cached when certain; unloaded item data gets re-checked next time
    if bag or certain then
        food = bag and { bag = bag, slot = slot, itemID = itemID } or false
    end
    return bag ~= nil
end

-- A loot or vendor action only needs a rescan if the food found last time moved or went.
-- Returns whether it did (the cached answer was dropped).
local function BagsChanged()
    if food and C_Container.GetContainerItemID(food.bag, food.slot) == food.itemID then return false end
    food = nil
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
    local expiration, _, secret = EspiUtils.ReadAura("player", wellFedName, "HELPFUL")
    if secret then
        return
    end
    if not expiration then
        return "missing"
    end
    if expiration == 0 then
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
-- Without these APIs Well Fed can never be read, so init returns "unsupported". Set at init; the
-- banner's visibility listener runs before that and on unsupported clients too, and checks it.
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

local EAT_PAUSE = 12 -- seconds before another click counts: Well Fed takes about 10 to arrive

-- What a click on the alert does: eat the food HasFoodItem found.
local function EatAction()
    local name = C_Item.GetItemNameByID and C_Item.GetItemNameByID(food.itemID)
    return { type = "item", item = "item:" .. food.itemID, label = "eat " .. (name or "your food"),
        pause = EAT_PAUSE, pausedText = "Food just used. You can click again in a few seconds." }
end

-- Evaluates the food state for the shared reminder: text, icon (nil: the default), delay and action.
local function Evaluate()
    local state, remaining = GetFoodState()
    -- remaining is always > 0 here, so a lead of 0 never shows the countdown.
    local due = state == "missing" or (remaining and remaining <= settings.lead)
    if not due then
        return nil, nil, remaining and remaining - settings.lead
    end
    -- Nothing to eat: no reminder. food stays nil while a food's data hasn't loaded, and
    -- no event says when it has.
    if not HasFoodItem() then
        return nil, nil, food == nil and UNSURE_RECHECK or nil
    end
    -- Can't eat while swimming. Recheck only when the reminder is due.
    if IsSwimming and IsSwimming() then return nil, nil, 1 end
    if state == "missing" then
        return "Food buff missing", nil, 1, EatAction() -- Check for entering water while the alert is up.
    end
    local text, delay = EspiUtils.FormatCountdown(remaining)
    return "Expires in " .. text, nil, delay, EatAction()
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
    elseif event == "PLAYER_LEVEL_UP" then
        levelReached = arg1 or 0
        food = food or nil -- "no food" may have been food above the old level
        EspiUtils.Food.RequestUpdate()
    elseif event == "UNIT_AURA" then
        -- Aura events arrive in bursts; update once after they settle.
        EspiUtils.Food.RequestUpdate()
    elseif event == "PLAYER_CONTROL_GAINED" then
        EspiUtils.Food.RequestUpdate() -- UnitOnTaxi can still be true at the moment of landing
    else
        UpdateReminder()
    end
end)

-- store: EspiUtilsDB.food.
function EspiUtils.InitializeFood(store)
    settings, supported = store, EspiUtils.Food.Load(store)
    if not supported then return "unsupported" end
    -- PLAYER_CONTROL_*: flight paths, where GetFoodState stays quiet. Not on every client.
    EspiUtils.Food.Start(events, { "PLAYER_UPDATE_RESTING", "ADDON_RESTRICTION_STATE_CHANGED",
        "SPELL_DATA_LOAD_RESULT", "BAG_UPDATE_DELAYED", "PLAYER_CONTROL_LOST", "PLAYER_CONTROL_GAINED",
        "PLAYER_LEVEL_UP" }, function()
        if C_Spell.RequestLoadSpellData then
            C_Spell.RequestLoadSpellData(WELL_FED)
        end
    end)
end
