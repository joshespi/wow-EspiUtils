-- Reads the items in the bags for the bag sort: what each one is and which section it goes in. It
-- reads no saved settings: Classify takes the on/off rules as an argument.

local _, EspiUtils = ...

local Plan = EspiUtils.BagPlan -- loaded first (see the TOC)
local Key, ID = Plan.Key, Plan.ID
local HEARTH, CAMPING, TOOLS, SETGEAR, TOYGEAR, HEIRLOOM =
    ID.HEARTH, ID.CAMPING, ID.TOOLS, ID.SETGEAR, ID.TOYGEAR, ID.HEIRLOOM
local OTHER, BOE, CONJURED, JUNK, BOUND, QUEST =
    ID.OTHER, ID.BOE, ID.CONJURED, ID.JUNK, ID.BOUND, ID.QUEST

-- Classification ------------------------------------------------------------

local HEARTHSTONE_ID = 6948

-- WoW Forever campfire kits and camp features:
-- https://www.wowhead.com/forever/guide/camping-overview-unlock-rewards
local CAMPING_IDS = {
    [279981] = true, [279961] = true, [279974] = true, -- Basic, Journeyman, Expert Campfire Kits
    [279957] = true, [279982] = true, -- Cookie's Feast, Iron Oven
    [279956] = true, [279970] = true, [279990] = true, -- Mana Well, Fermenter, Alchemy Laboratory
    [279944] = true, [279988] = true, [279955] = true, -- Sharpening Wheel, Anvil, Master Forge
    [279976] = true, [279985] = true, [279987] = true, -- Enchanted Lute, Arcane Salvager, Arcane Forge
    [279950] = true, [279949] = true, [279989] = true, -- Reagent Bot, Repair Bot, Anarchist's Workbench
    [279962] = true, [279964] = true, [279947] = true, -- Incense Candle, Greenhouse, Seed Hybridizer
    [279978] = true, [279941] = true, [279945] = true, -- Camp Tent, Tanning Rack, Sewing Machine
    [279960] = true, [279948] = true, [279952] = true, -- Lodestone, Rock Garden, Molten Foundry
    [279979] = true, [279969] = true, [279938] = true, -- Camp Chair, Field Guide, Trapper's Workbench
    [279972] = true, [279973] = true, -- Faction Banners (Horde and Alliance)
    [279943] = true, [279959] = true, -- Spinning Wheel, Loom
    [279968] = true, [279940] = true, [279951] = true, -- First Aid Kit, Toxin Study, Plague Doctor's Laboratory
    [279967] = true, [279965] = true, [279966] = true, -- Fish Bowl, Fishing Rack, Fishing Hut
    -- not in the guide above:
    [211527] = true, -- Cozy Sleeping Bag
    [289439] = true, -- Pouch of Violet Dust
}

-- profession and rogue tools, kept near the front for easy access. Newer tools are
-- ItemClass.Profession and fishing poles are a weapon subclass; these are the classic ones
-- (some are typed as weapons or misc, so they're matched by ID).
local TOOL_IDS = {
    [2901] = true,  -- Mining Pick
    [5956] = true,  -- Blacksmith Hammer
    [7005] = true,  -- Skinning Knife
    [6219] = true,  -- Arclight Spanner
    [10498] = true, -- Gyromatic Micro-Adjustor
    [5060] = true,  -- Thieves' Tools
    [6218] = true, [6339] = true, [11130] = true, [11145] = true, [16207] = true, -- Runed Copper..Arcanite Rod
    [20815] = true, -- Jeweler's Kit
    [20824] = true, -- Simple Grinder
}

-- gear kept for its Use effect, not to wear: sorts like a toy
local TOYGEAR_IDS = {
    [63352] = true, [63353] = true, -- Shroud of Cooperation (Alliance, Horde)
    [63206] = true, [63207] = true, -- Wrap of Unity (Alliance, Horde)
    [65360] = true, [65274] = true, -- Cloak of Coordination (Alliance, Horde)
}

local SLOT_ORDER = {
    INVTYPE_HEAD = 1, INVTYPE_NECK = 2, INVTYPE_SHOULDER = 3, INVTYPE_CLOAK = 4,
    INVTYPE_CHEST = 5, INVTYPE_ROBE = 5, INVTYPE_BODY = 6, INVTYPE_TABARD = 7,
    INVTYPE_WRIST = 8, INVTYPE_HAND = 9, INVTYPE_WAIST = 10, INVTYPE_LEGS = 11,
    INVTYPE_FEET = 12, INVTYPE_FINGER = 13, INVTYPE_TRINKET = 14,
    INVTYPE_WEAPON = 15, INVTYPE_2HWEAPON = 15, INVTYPE_WEAPONMAINHAND = 15,
    INVTYPE_RANGED = 15, INVTYPE_RANGEDRIGHT = 15,
    INVTYPE_WEAPONOFFHAND = 16, INVTYPE_SHIELD = 16, INVTYPE_HOLDABLE = 16,
}

-- Warbound by the item's bind type. Not ToBnetAccountUntilEquipped: once worn that's soulbound,
-- so it's checked on the bag slot instead.
local WARBOUND = {}
if Enum and Enum.ItemBind then
    if Enum.ItemBind.ToWoWAccount then WARBOUND[Enum.ItemBind.ToWoWAccount] = true end
    if Enum.ItemBind.ToBnetAccount then WARBOUND[Enum.ItemBind.ToBnetAccount] = true end
end

-- gear you can still trade or send to an alt sorts as BoE: unbound, Warbound, or Warbound
-- until equipped (loc is the item's bag slot)
local function IsTradeable(info, static, loc)
    return not info.isBound or WARBOUND[static.bindType]
        or (C_Item.IsBoundToAccountUntilEquip and C_Item.IsBoundToAccountUntilEquip(loc))
end

-- no API for this: the tooltip's "Conjured Item" line is the only signal
local HasConjuredLine = EspiUtils.ItemTooltipTest(function(text) return text == ITEM_CONJURED end, false)
-- Sets rec.partial when the tooltip hasn't loaded yet.
local function IsConjured(bag, slot, rec)
    local conjured = HasConjuredLine(bag, slot, rec.itemID)
    if conjured == nil then rec.partial = true end
    return conjured == true
end

local FISHING_POLE = Enum.ItemWeaponSubclass and Enum.ItemWeaponSubclass.Fishingpole or 20
local function IsTool(itemID, classID, subClassID)
    return TOOL_IDS[itemID] == true
        or (Enum.ItemClass.Profession ~= nil and classID == Enum.ItemClass.Profession)
        or (classID == Enum.ItemClass.Weapon and subClassID == FISHING_POLE)
end

local function IsQuestItem(bag, slot, classID)
    if classID == Enum.ItemClass.Questitem then return true end
    if C_Container.GetContainerItemQuestInfo then
        local q = C_Container.GetContainerItemQuestInfo(bag, slot)
        return q ~= nil and q.isQuestItem == true
    end
    return false
end

local function IsGear(classID, equipLoc)
    return (classID == Enum.ItemClass.Weapon or classID == Enum.ItemClass.Armor)
        and equipLoc ~= nil and equipLoc ~= "" and equipLoc ~= "INVTYPE_NON_EQUIP_IGNORE"
end

-- sets in block order (an item's set rank is its index): assigned spec first, then unassigned by name
local function BuildSets()
    local sets = {}
    if not C_EquipmentSet then return sets end
    for _, id in ipairs(C_EquipmentSet.GetEquipmentSetIDs() or {}) do
        local name = C_EquipmentSet.GetEquipmentSetInfo(id)
        if name then
            sets[#sets + 1] = {
                name = name, lname = name:lower(), needle = ", " .. name .. ", ",
                spec = C_EquipmentSet.GetEquipmentSetAssignedSpec(id),
            }
        end
    end
    table.sort(sets, function(a, b)
        local sa, sb = a.spec or 1000, b.spec or 1000
        if sa ~= sb then return sa < sb end
        if a.lname ~= b.lname then return a.lname < b.lname end
        return a.name < b.name
    end)
    return sets
end

-- lowest rank of any known set named in setList (plain find: names may hold commas);
-- #sets + 1 for a set we don't know by name
local function SetRank(setList, sets)
    local hay = ", " .. setList .. ", "
    for rank, s in ipairs(sets) do
        if hay:find(s.needle, 1, true) then return rank end
    end
    return #sets + 1
end

-- reused: Classify never keeps it. nil on a client with no ItemLocation API
local loc = ItemLocation and ItemLocation:CreateEmpty()

local GetItemFamily = C_Item.GetItemFamily or GetItemFamily

-- Static per-item data, looked up once per itemID instead of on every pass.
-- itemID -> { equipLoc, classID, subClassID, reagent, bindType, maxStack, family }
local staticInfo = {}
local function StaticInfo(itemID)
    local s = staticInfo[itemID]
    if not s then
        local _, _, _, equipLoc, _, classID, subClassID = C_Item.GetItemInfoInstant(itemID)
        s = { equipLoc = equipLoc, classID = classID, subClassID = subClassID }
        staticInfo[itemID] = s
    end
    -- the fields below are only cached once the item data has loaded
    if s.reagent == nil then
        local name, _, _, _, _, _, _, _, _, _, _, _, _, bindType, _, _, isReagent = C_Item.GetItemInfo(itemID)
        if name then
            s.reagent = isReagent == true
            s.bindType = bindType
        end
    end
    s.maxStack = s.maxStack or C_Item.GetItemMaxStackSizeByID(itemID)
    s.family = s.family or GetItemFamily and GetItemFamily(itemID)
    return s
end

local function SlotKey(info)
    if not (info and info.itemID) then return "" end
    return Key(info.hyperlink or tostring(info.itemID), info.stackCount or 1)
end

-- reagent and profession bags use Camping, Tools, Other, Junk and Quest Items.
-- partial is set on a record whose item data or tooltip hasn't loaded: Scan classifies it again.
local function Classify(bag, slot, info, sets, general, rules)
    local itemID = info.itemID
    local count = info.stackCount or 1
    local link = info.hyperlink or tostring(itemID)
    local quality = info.quality or 0
    local static = StaticInfo(itemID)
    local equipLoc, classID, subClassID = static.equipLoc, static.classID, static.subClassID
    loc:SetBagAndSlot(bag, slot)
    local gear = IsGear(classID, equipLoc)

    local rec = {
        itemID = itemID, link = link, count = count, key = SlotKey(info),
        quality = quality, locked = info.isLocked,
        name = (info.itemName or ""):lower(),
        classID = classID or 0, subClassID = subClassID or 0,
        isBag = classID == Enum.ItemClass.Container,
        ilvl = C_Item.GetCurrentItemLevel(loc) or 0,
        slotOrder = gear and SLOT_ORDER[equipLoc] or 99,
        setRank = 0,
        reqLevel = 0, -- level needed to equip it; only read for tradeable gear
        reagent = static.reagent == true, -- isCraftingReagent
        maxStack = static.maxStack, family = static.family or 0,
        partial = info.quality == nil or static.reagent == nil or static.maxStack == nil,
    }

    if rules.hearthFirst and itemID == HEARTHSTONE_ID then
        rec.section = HEARTH
    elseif rules.camping and CAMPING_IDS[itemID] then
        rec.section = CAMPING
    elseif rules.tools and IsTool(itemID, classID, subClassID) then
        rec.section = TOOLS
    elseif rules.junk and quality == Enum.ItemQuality.Poor then
        rec.section = JUNK
    elseif rules.questItems and IsQuestItem(bag, slot, classID) then
        rec.section = QUEST
    elseif not general then
        rec.section = OTHER
    elseif rules.toyGear and TOYGEAR_IDS[itemID] then
        rec.section = TOYGEAR
    elseif rules.conjured and IsConjured(bag, slot, rec) then
        rec.section = CONJURED
    elseif not gear then
        rec.section = OTHER
    else
        local inSet, setList
        if rules.setGear and C_Container.GetContainerItemEquipmentSetInfo then
            inSet, setList = C_Container.GetContainerItemEquipmentSetInfo(bag, slot)
        end
        if inSet then
            rec.section = SETGEAR
            rec.setRank = SetRank(setList or "", sets)
        elseif rules.heirloom and quality == Enum.ItemQuality.Heirloom then
            rec.section = HEIRLOOM
        elseif not rules.splitBound or IsTradeable(info, static, loc) then
            rec.section = BOE
            -- by link: copies of one item can need different levels
            local _, _, _, _, reqLevel = C_Item.GetItemInfo(link)
            rec.reqLevel = reqLevel or 0
            if not reqLevel then rec.partial = true end
        else
            rec.section = BOUND
        end
    end
    return rec
end

-- Scan ----------------------------------------------------------------------

-- One record per occupied position; empty positions stay nil (the table has holes).
-- recs and moved (optional): the previous pass's records and the slots it moved, each with the
-- key the move should have left there. Only moved slots, slots whose item changed and partial
-- records are classified again; the rest keep their record with a fresh lock state. The second
-- return is true when a slot doesn't hold what the last pass left there, or a record was
-- partial: the region may sort differently now.
local function Scan(region, sets, rules, recs, moved)
    recs, moved = recs or {}, moved or {}
    local changed = false
    for i = 1, region.n do
        local s = region.slots[i]
        local info = C_Container.GetContainerItemInfo(s.bag, s.slot)
        local old, key = recs[i], SlotKey(info)
        local expected = moved[s] or (old and old.key or "")
        if key ~= expected or (old and old.partial) then changed = true end
        if key == "" then
            recs[i] = nil
        elseif old and not moved[s] and not old.partial and old.key == key then
            old.locked = info.isLocked
        else
            recs[i] = Classify(s.bag, s.slot, info, sets, region.general, rules)
        end
    end
    return recs, changed
end

EspiUtils.BagRulesCore = {
    BuildSets = BuildSets,
    StaticInfo = StaticInfo,
    SlotKey = SlotKey,
    Scan = Scan,
}
