-- The bag sort module: settings, log, which slots to sort, preview, bank deposit, the Clean Up buttons
-- and commands. BagPlan.lua plans the moves and BagSort.lua runs them.

local _, EspiUtils = ...

local ROW_TOL = 2          -- px; button tops are floats
local LOG_MAX = 200        -- lines kept in EspiUtilsAccountDB.bags.log
local LOG_SLACK = 50       -- the log may grow this far past LOG_MAX before it is trimmed
local LOG_SHOW = 15        -- lines "/espiutils bags log" prints

local defaults = {
    enabled = true,  -- Clean Up button uses the Espi Utils sort
    bank = true,     -- the bank's Clean Up button uses the Espi Utils sort
    mergeBank = true, -- partial stacks in the bags top up the open bank's
    depositReagents = false, -- Clean Up at an open bank deposits crafting reagents first
    hearthFirst = false, -- group the standard Hearthstone separately (key kept for saved settings)
    camping = true,  -- camping items get their own section at the front
    tools = true,    -- profession and rogue tools get their own section
    setGear = true,  -- equipment-set gear is grouped together
    toyGear = true,  -- use-effect gear sorts like a toy
    heirloom = true, -- heirlooms get their own section
    conjured = true, -- conjured items get their own section
    splitBound = true, -- bound gear separate from tradeable (BoE) gear
    junk = true,     -- grey items get their own section
    questItems = true, -- quest items get their own section
    debug = false,   -- per-pass detail in chat and the log
}

local db

-- all loaded first (see the TOC)
local Plan, Core, BagSort = EspiUtils.BagPlan, EspiUtils.BagRulesCore, EspiUtils.BagSort
local SECTIONS, SIDES, RANK = Plan.SECTIONS, Plan.SIDES, Plan.RANK
local SETGEAR, JUNK, QUEST = Plan.ID.SETGEAR, Plan.ID.JUNK, Plan.ID.QUEST
local BuildSets, StaticInfo = Core.BuildSets, Core.StaticInfo

local Print = EspiUtils.Printer("Bags", "66ccff")

-- run history in EspiUtilsAccountDB.bags.log; WoW writes it to disk on /reload or logout
local function Log(msg)
    local log = db.log
    log[#log + 1] = date("%m-%d %H:%M:%S ") .. msg
    -- Trim in batches: one shift per LOG_SLACK lines instead of one per line.
    local n = #log
    if n > LOG_MAX + LOG_SLACK then
        local drop = n - LOG_MAX
        for i = 1, LOG_MAX do log[i] = log[i + drop] end
        for i = n, LOG_MAX + 1, -1 do log[i] = nil end
    end
end

local function Say(msg)
    Log(msg)
    Print(msg)
end

local frame = CreateFrame("Frame")

-- Regions -------------------------------------------------------------------

local function Ignored(bag)
    if bag == Enum.BagIndex.Backpack then return C_Container.GetBackpackAutosortDisabled() end
    return C_Container.GetBagSlotFlag(bag, Enum.BagSlotFlags.DisableAutoSort)
end

local function UsingCombinedBags()
    return ContainerFrameSettingsManager and ContainerFrameSettingsManager:IsUsingCombinedBags()
end

-- combined bags on but hidden: their on-screen order can't be read
local function CombinedBagsClosed()
    return UsingCombinedBags() and not ContainerFrameCombinedBags:IsShown()
end

-- Reading order of the combined backpack, from the real buttons, and a description of
-- where it came from. Slots the buttons don't cover keep their fallback order at the end.
-- When the screen can't be read: the slot order, nil, and why.
local function DisplayOrder(slots)
    if not UsingCombinedBags() then
        return slots, nil, "combined bags off"
    end
    if CombinedBagsClosed() then -- only if WithBagsShown couldn't open them
        return slots, nil, "bags closed"
    end
    local cf = ContainerFrameCombinedBags

    local byId = {}
    for _, s in ipairs(slots) do byId[s.bag * 1000 + s.slot] = s end

    local btns, seen = {}, {}
    for _, btn in cf:EnumerateValidItems() do
        local bag, slot = btn:GetBagID(), btn:GetID()
        local top, left = btn:GetTop(), btn:GetLeft()
        local s = bag and slot and byId[bag * 1000 + slot]
        if s and top and left and not seen[s] then
            seen[s] = true
            btns[#btns + 1] = { s = s, top = top, left = left }
        end
    end
    table.sort(btns, function(a, b) return a.top > b.top end)

    local out, i = {}, 1
    while i <= #btns do
        local row, rowTop = {}, btns[i].top
        while i <= #btns and rowTop - btns[i].top <= ROW_TOL do
            row[#row + 1] = btns[i]
            i = i + 1
        end
        table.sort(row, function(a, b) return a.left < b.left end)
        for _, e in ipairs(row) do out[#out + 1] = e.s end
    end
    for _, s in ipairs(slots) do
        if not seen[s] then out[#out + 1] = s end
    end
    local missing = #slots - #btns
    return out, missing > 0 and ("screen, %d slots appended"):format(missing) or "screen"
end

local function AllSlots(bag)
    local slots = {}
    for slot = 1, EspiUtils.NumSlots(bag) do
        slots[slot] = { bag = bag, slot = slot }
    end
    return slots
end

-- family: the item types the bag accepts (0: no restriction)
local function NewRegion(slots, general, label, family)
    return { slots = slots, n = #slots, general = general, label = label, family = family or 0 }
end

-- the general bags share one region (first, in display order); reagent and profession bags sort alone
local function BuildRegions()
    local regions, general = {}, {}
    for bag = Enum.BagIndex.Backpack, EspiUtils.LAST_BAG do
        local slots = AllSlots(bag)
        if #slots > 0 and not Ignored(bag) then
            local _, family = C_Container.GetContainerNumFreeSlots(bag)
            if bag ~= Enum.BagIndex.ReagentBag and (family or 0) == 0 then
                for _, s in ipairs(slots) do general[#general + 1] = s end
            else
                local region = NewRegion(slots, false, ("bag %d: %d slots"):format(bag, #slots), family)
                region.reagent = bag == Enum.BagIndex.ReagentBag
                region.mergeRank = RANK.SPECIAL
                regions[#regions + 1] = region
            end
        end
    end
    if #general > 0 then
        local slots, order, fallback = DisplayOrder(general)
        local label = ("general %d slots (%s)"):format(#slots, order or "fallback: " .. fallback)
        local region = NewRegion(slots, true, label)
        region.mergeRank = RANK.GENERAL
        table.insert(regions, 1, region)
    end
    return regions
end

-- The bank type on screen (character or warband), or nil when no bank is open for use.
local function OpenBankType()
    local B = C_Bank
    if not (B and B.CanUseBank and B.FetchPurchasedBankTabData and B.IsItemAllowedInBankType) then return nil end
    if not (BankPanel and BankPanel.GetActiveBankType and BankPanel:IsVisible()) then return nil end
    local bankType = BankPanel:GetActiveBankType()
    return bankType and B.CanUseBank(bankType) and bankType or nil
end

-- whether the game lets the item in the bag slot into the bank without asking the player first
local itemLoc = ItemLocation and ItemLocation:CreateEmpty()
local function AllowedInBank(bankType, s)
    itemLoc:SetBagAndSlot(s.bag, s.slot)
    if C_Item.CanBeRefunded and C_Item.CanBeRefunded(itemLoc) then return false end
    return C_Bank.IsItemAllowedInBankType(bankType, itemLoc)
end

-- The open bank's tabs. Each retail tab sorts alone, so items stay in the tab the player chose.
-- Where the bank holds bags instead (WoW Forever), it shows them as one grid: the plain ones
-- share one region, first, and profession bags sort alone.
local function BuildBankRegions(bankType)
    local regions, general = {}, {}
    local oneGrid = C_Bank.ShouldUsePlayerBagsInBank and C_Bank.ShouldUsePlayerBagsInBank()
    for index, tab in ipairs(C_Bank.FetchPurchasedBankTabData(bankType) or {}) do
        local slots = AllSlots(tab.ID)
        if #slots > 0 and bit.band(tab.depositFlags or 0, Enum.BagSlotFlags.DisableAutoSort) == 0 then
            local _, family = C_Container.GetContainerNumFreeSlots(tab.ID)
            family = family or 0
            if oneGrid and family == 0 then
                for _, s in ipairs(slots) do general[#general + 1] = s end
            else
                regions[#regions + 1] = NewRegion(slots, family == 0,
                    ("bank tab %d: %d slots"):format(index, #slots), family)
            end
        end
    end
    if #general > 0 then
        table.insert(regions, 1, NewRegion(general, true, ("bank %d slots"):format(#general)))
    end
    local function Accepts(s) return AllowedInBank(bankType, s) end
    for _, region in ipairs(regions) do
        region.bank, region.accepts = true, Accepts
        region.mergeRank = region.general and RANK.BANK or RANK.BANK_SPECIAL
    end
    return regions
end

-- Adds others to regions for their partial stacks only: they aren't sorted. Not general, so
-- Classify skips the checks that only matter for sorting.
local function AddMergeOnly(regions, others)
    for _, region in ipairs(others) do
        region.mergeOnly, region.general = true, false
        regions[#regions + 1] = region
    end
end

-- Start a sort -------------------------------------------------------------

-- Classify needs an ItemLocation; without it every pass would error.
local function Supported()
    if ItemLocation then return true end
    Say("this client has no ItemLocation API; see /espiutils bags probe")
    return false
end

-- The on/off group settings Classify reads, copied: a change made mid-sort waits for the next one.
local function CurrentRules()
    local rules = {}
    for _, section in ipairs(SECTIONS) do
        if section.setting then rules[section.setting] = db[section.setting] end
    end
    return rules
end

-- Says why no sort can start now, if so.
local function CanStart()
    if BagSort.IsRunning() then
        Say("already sorting")
        return false
    end
    if not Supported() then return false end
    if InCombatLockdown() then
        Say("can't sort in combat")
        return false
    end
    if GetCursorInfo() then
        Say("drop the item on your cursor first")
        return false
    end
    return true
end

-- onDone(result, locked): runs when the sort finishes, after the result is logged, with the
-- result line and the locked-items note (nil when none). Without it the sort stays quiet (the
-- Clean Up click): chat gets the result only with debug on, and otherwise just the locked note.
local function StartSort(regions, onDone)
    local labels = {}
    for _, region in ipairs(regions) do
        if not region.mergeOnly then labels[#labels + 1] = region.label end
    end
    Log("sort: " .. table.concat(labels, ", "))
    if db.debug then
        Print("sorting... /espiutils bags stop to cancel")
    end

    BagSort.Start({
        regions = regions, sets = BuildSets(), layout = Plan.SortLayout(db.order), rules = CurrentRules(),
        debug = function() return db.debug end,
        log = Say,
        onStop = Say,
        onFinish = function(result, locked)
            Log(result)
            if onDone then
                onDone(result, locked)
            elseif db.debug then
                Print(result)
            elseif locked then
                Print(locked)
            end
        end,
    })
end

-- Sorts the bags; their partial stacks also top up those in the open bank.
local function Sort(onDone)
    if not CanStart() then return end
    -- the fallback order would fight the next sort made with the bags open
    -- (WithBagsShown opens them for the button and command, so this is only a guard)
    if CombinedBagsClosed() then
        Say("open your bags first")
        return
    end
    local regions = BuildRegions()
    if #regions == 0 then
        Say("no bags to sort")
        return
    end
    local bankType = db.mergeBank and OpenBankType()
    if bankType then AddMergeOnly(regions, BuildBankRegions(bankType)) end
    StartSort(regions, onDone)
end

-- Sorts the bank on screen; partial stacks in the bags also top up those in it.
local function SortBank(onDone)
    if not CanStart() then return end
    local bankType = OpenBankType()
    if not bankType then
        Say("open your bank first")
        return
    end
    local regions = BuildBankRegions(bankType)
    if #regions == 0 then
        Say("no bank tabs to sort")
        return
    end
    if db.mergeBank then AddMergeOnly(regions, BuildRegions()) end
    StartSort(regions, onDone)
end

-- Preview -------------------------------------------------------------------

local function Preview()
    if not Supported() then return end
    local region = BuildRegions()[1] -- the general region always comes first
    if not (region and region.general) then
        Print("no general bags to sort")
        return
    end

    local sets = BuildSets()
    local recs = Core.Scan(region, sets, CurrentRules())
    local counts, perSet, total = {}, {}, 0
    for i = 1, region.n do
        local r = recs[i]
        if r then
            total = total + 1
            counts[r.section] = (counts[r.section] or 0) + 1
            if r.section == SETGEAR then perSet[r.setRank] = (perSet[r.setRank] or 0) + 1 end
        end
    end

    Print(("%d items in %d general slots"):format(total, region.n))
    for _, side in ipairs(SIDES) do
        Print(side == "top" and "Top" or "Bottom")
        for _, sec in ipairs(db.order[side]) do
            Print(("%s: %d"):format(SECTIONS[sec].name, counts[sec] or 0))
            if sec == SETGEAR then
                for rank, s in ipairs(sets) do
                    local spec = s.spec and (" (spec " .. s.spec .. ")") or ""
                    Print(("  %s%s: %d"):format(s.name, spec, perSet[rank] or 0))
                end
                if perSet[#sets + 1] then
                    Print(("  (unmatched set): %d"):format(perSet[#sets + 1]))
                end
            end
        end
    end
end

-- The order is read from the combined bag buttons, so they must be on screen: opens closed
-- combined bags and runs fn next frame, once the buttons are laid out. For the Sort now and
-- Preview buttons and commands, which are used with the bags closed. A second call while one
-- waits is dropped.
local waitingForBags = false
local function WithBagsShown(fn)
    if waitingForBags then return end
    if not CombinedBagsClosed() then
        fn()
        return
    end
    -- Bags opened by addon code are tainted: using an item from them in combat gets blocked.
    if InCombatLockdown() then
        Say("can't open your bags in combat")
        return
    end
    OpenAllBags()
    waitingForBags = true
    C_Timer.After(0, function()
        waitingForBags = false
        fn()
    end)
end

-- The sort command and the Sort now button say how it went.
local function SortNow() WithBagsShown(function() Sort(Print) end) end
local function PreviewNow() WithBagsShown(Preview) end

-- Probe ---------------------------------------------------------------------

-- reports which APIs this client has, so unsupported ones can be worked around
local function Probe()
    local C, I, B = C_Container or {}, C_Item or {}, C_Bank or {}
    local checks = {
        { "C_Container", C_Container }, { "C_Container.GetContainerItemInfo", C.GetContainerItemInfo },
        { "C_Container.PickupContainerItem", C.PickupContainerItem },
        { "C_Container.SplitContainerItem", C.SplitContainerItem },
        { "C_Container.UseContainerItem", C.UseContainerItem },
        { "C_Container.GetContainerNumSlots", C.GetContainerNumSlots },
        { "C_Container.GetContainerNumFreeSlots", C.GetContainerNumFreeSlots },
        { "C_Container.GetBagSlotFlag", C.GetBagSlotFlag },
        { "C_Container.GetBackpackAutosortDisabled", C.GetBackpackAutosortDisabled },
        { "C_Container.GetContainerItemEquipmentSetInfo", C.GetContainerItemEquipmentSetInfo },
        { "C_Container.GetContainerItemQuestInfo", C.GetContainerItemQuestInfo },
        { "C_Item.GetItemInfo", I.GetItemInfo }, { "C_Item.GetItemInfoInstant", I.GetItemInfoInstant },
        { "C_Item.GetCurrentItemLevel", I.GetCurrentItemLevel },
        { "C_Item.GetItemMaxStackSizeByID", I.GetItemMaxStackSizeByID },
        { "GetItemFamily", I.GetItemFamily or GetItemFamily },
        { "C_Item.IsBoundToAccountUntilEquip", I.IsBoundToAccountUntilEquip },
        { "ItemLocation", ItemLocation },
        { "C_TooltipInfo.GetBagItem", C_TooltipInfo and C_TooltipInfo.GetBagItem },
        { "C_Item.CanBeRefunded", I.CanBeRefunded },
        { "C_Bank", C_Bank }, { "C_Bank.CanUseBank", B.CanUseBank },
        { "C_Bank.FetchPurchasedBankTabData", B.FetchPurchasedBankTabData },
        { "C_Bank.IsItemAllowedInBankType", B.IsItemAllowedInBankType },
        { "C_Bank.ShouldUsePlayerBagsInBank", B.ShouldUsePlayerBagsInBank },
        { "BankPanel.GetActiveBankType", BankPanel and BankPanel.GetActiveBankType },
        { "BankPanel.AutoSortButton", BankPanel and BankPanel.AutoSortButton },
        { "C_EquipmentSet", C_EquipmentSet }, { "C_Timer.NewTicker", C_Timer and C_Timer.NewTicker },
        { "Enum.BagIndex", Enum and Enum.BagIndex },
        { "Enum.BagIndex.ReagentBag", Enum and Enum.BagIndex and Enum.BagIndex.ReagentBag },
        { "Enum.BagSlotFlags", Enum and Enum.BagSlotFlags },
        { "Enum.ItemBind", Enum and Enum.ItemBind }, { "Enum.ItemClass", Enum and Enum.ItemClass },
        { "Enum.ItemQuality", Enum and Enum.ItemQuality },
        { "Enum.BankType", Enum and Enum.BankType },
        { "Enum.PlayerInteractionType", Enum and Enum.PlayerInteractionType },
        { "ContainerFrameCombinedBags", ContainerFrameCombinedBags },
        { "ContainerFrameSettingsManager", ContainerFrameSettingsManager },
        { "BagItemAutoSortButton", BagItemAutoSortButton },
        { "SOUNDKIT", SOUNDKIT }, { "ITEM_CONJURED", ITEM_CONJURED },
    }
    local missing = 0
    for _, c in ipairs(checks) do
        if not c[2] then
            missing = missing + 1
            Say("MISSING " .. c[1])
        end
    end
    local build = select(4, GetBuildInfo())
    Say(("probe on interface %s: %d of %d missing"):format(tostring(build), missing, #checks))
end

-- Bank deposit --------------------------------------------------------------

local bankOpen = false

-- sends every unlocked crafting reagent in the bags to the bank, except from bags set to
-- "Ignore this bag"; returns the slots they were in, { { bag = , slot = }, ... }
local function DepositReagents()
    local sent = {}
    for bag = Enum.BagIndex.Backpack, EspiUtils.LAST_BAG do
        for slot = 1, Ignored(bag) and 0 or EspiUtils.NumSlots(bag) do
            local info = C_Container.GetContainerItemInfo(bag, slot)
            if info and not info.isLocked and StaticInfo(info.itemID).reagent then
                C_Container.UseContainerItem(bag, slot, nil, Enum.BankType and Enum.BankType.Character)
                sent[#sent + 1] = { bag = bag, slot = slot }
            end
        end
    end
    return sent
end

-- Sorts once every deposit has landed: after a BAG_UPDATE_DELAYED, when none of the deposited
-- slots is locked any more, or after 2s at the latest.
-- depositWait is the fallback timer; it is cancelled so a stale one can't end a later deposit early.
local depositWait
local deposited -- the slots DepositReagents sent, while waiting

-- Returns whether a sort was waiting for deposits; it won't run now.
local function CancelDepositWait()
    if not depositWait then return false end
    depositWait:Cancel()
    depositWait, deposited = nil, nil
    frame:UnregisterEvent("BAG_UPDATE_DELAYED")
    frame:UnregisterEvent("ITEM_LOCK_CHANGED")
    return true
end

local function FinishDeposit()
    if CancelDepositWait() then Sort() end
end

-- The bag events can arrive while later deposits are still on their way.
local function CheckDeposit()
    for _, place in ipairs(deposited or {}) do
        local info = C_Container.GetContainerItemInfo(place.bag, place.slot)
        if info and info.isLocked then
            -- The last slot can unlock after the last bag update. Not registered before the first
            -- one: the slots also report when they lock.
            frame:RegisterEvent("ITEM_LOCK_CHANGED")
            return
        end
    end
    FinishDeposit()
end

local function SortAfterDeposit(slots)
    if depositWait then return end
    deposited = slots
    frame:RegisterEvent("BAG_UPDATE_DELAYED")
    depositWait = C_Timer.NewTimer(2, FinishDeposit)
end

-- Button hook ---------------------------------------------------------------

-- Makes a plain click run sort while the setting is on; Shift-click stays Blizzard's.
local function HookButton(btn, setting, sort)
    local blizzardClick = btn:GetScript("OnClick")
    btn:SetScript("OnClick", function(self, ...)
        if IsShiftKeyDown() or not db[setting] then
            if blizzardClick then return blizzardClick(self, ...) end
            return
        end
        if depositWait then return end -- a sort already follows the deposits
        PlaySound(SOUNDKIT.UI_BAG_SORTING_01)
        sort()
    end)
    btn:HookScript("OnEnter", function()
        if not db[setting] then return end -- a plain click already is Blizzard's sort
        GameTooltip:AddLine("Espi Utils: Shift-click for Blizzard sort", 0.6, 0.6, 0.6)
        GameTooltip:Show()
    end)
end

local function CleanUpBags()
    if not CanStart() then return end
    local sent = db.depositReagents and bankOpen and DepositReagents() or {}
    if #sent > 0 then
        SortAfterDeposit(sent)
    else
        Sort()
    end
end

-- Events --------------------------------------------------------------------

frame:SetScript("OnEvent", function(_, event, arg1)
    if event == "PLAYER_LOGIN" then
        EspiUtils.WhenFrame(function() return BagItemAutoSortButton end, nil, function(btn)
            HookButton(btn, "enabled", CleanUpBags)
        end, {
            missing = function() Print("Clean Up button not found, use /espiutils bags sort") end,
        })
        -- not on every client; /espiutils bags probe says when it's missing
        EspiUtils.WhenFrame(function() return BankPanel and BankPanel.AutoSortButton end, nil, function(btn)
            HookButton(btn, "bank", SortBank)
        end)
    elseif event == "BAG_UPDATE_DELAYED" or event == "ITEM_LOCK_CHANGED" then
        CheckDeposit()
    elseif event == "BANKFRAME_CLOSED" then
        BagSort.BankClosed()
    elseif event == "PLAYER_REGEN_DISABLED" then
        BagSort.Stop("combat started")
    elseif event == "PLAYER_INTERACTION_MANAGER_FRAME_SHOW" or event == "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" then
        local types, shown = Enum.PlayerInteractionType, event == "PLAYER_INTERACTION_MANAGER_FRAME_SHOW"
        if not (types and arg1) then return end
        if arg1 == types.Banker then bankOpen = shown end
        -- the other two: banks that hold only the character's or only the warband's tabs
        if not shown and (arg1 == types.Banker or arg1 == types.CharacterBanker or arg1 == types.AccountBanker) then
            BagSort.BankClosed()
        end
    end
end)

-- Drops a log line that isn't text.
local function CleanLine(line)
    return type(line) == "string" and line or nil
end

function EspiUtils.InitBagRules(settings)
    db = settings
    EspiUtils.ApplyDefaults(db, defaults)
    local valid, added = Plan.NormalizeOrder(db.order)
    if not valid then db.order = Plan.DefaultOrder(db.pinBound ~= false) end
    db.pinBound = nil
    -- questToJunk (before Quest Items had a group) sorted quest items right after the grey ones
    if db.questToJunk ~= nil then
        if (not valid or added[QUEST]) and db.questToJunk and db.junk then
            local side, index = Plan.FindSection(db.order, JUNK)
            Plan.MoveSection(db.order, QUEST, side, index + 1)
        end
        db.questToJunk = nil
    end
    EspiUtils.CompactList(EspiUtils.SubTable(db, "log"), CleanLine)
    frame:RegisterEvent("PLAYER_LOGIN")
    frame:RegisterEvent("PLAYER_REGEN_DISABLED")
    -- Only for the bank; not on every client.
    EspiUtils.RegisterEvents(frame, { "BANKFRAME_CLOSED", "PLAYER_INTERACTION_MANAGER_FRAME_SHOW", "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" })
end

-- Turns one of the on/off settings in defaults on or off.
local function Set(key, on)
    if defaults[key] == nil then return end
    db[key] = on and true or false
end

-- used by the options screen
EspiUtils.Bags = {
    GetSettings = function() return db end,
    Set = Set,
    Sections = SECTIONS,
    Sides = SIDES,
    MoveSection = function(section, side, index) Plan.MoveSection(db.order, section, side, index) end,
    Sort = SortNow,
    Preview = PreviewNow,
    ResetDefaults = function()
        EspiUtils.ApplyDefaults(db, defaults, { overwrite = true })
        db.order = Plan.DefaultOrder(true)
    end,
}

-- Commands ------------------------------------------------------------------

-- command word -> the section it toggles, from SECTIONS, in section order for the help line
local TOGGLES, toggleWords = {}, {}
for _, section in ipairs(SECTIONS) do
    if section.command then
        TOGGLES[section.command] = section
        toggleWords[#toggleWords + 1] = section.command
    end
end

local HELP = {
    "/espiutils bags sort - sort your bags now",
    "/espiutils bags bank - sort the open bank now",
    "/espiutils bags stop - cancel a sort in progress",
    "/espiutils bags preview - list what each section would hold, moves nothing",
    "/espiutils bags probe - list which game APIs this client is missing",
    "/espiutils bags on - Clean Up button uses the Espi Utils sort",
    "/espiutils bags off - Clean Up button uses Blizzard's sort",
    "/espiutils bags " .. table.concat(toggleWords, " | ") .. " - toggle that group",
    ("/espiutils bags log - show the last %d log lines"):format(LOG_SHOW),
    "/espiutils bags debug - toggle per-pass detail in chat and the log",
    "Shift-click Clean Up for Blizzard's sort",
}

-- action is already lowercased by the /espiutils dispatcher; words after it are ignored.
function EspiUtils.HandleBagsCommand(action)
    if action == "sort" then
        SortNow()
    elseif action == "bank" then
        if depositWait then
            Say("already sorting") -- a bag sort follows the deposits
        else
            SortBank(Print)
        end
    elseif action == "stop" then
        if BagSort.IsRunning() then
            BagSort.Stop("cancelled")
        elseif CancelDepositWait() then
            Print("sort cancelled")
        else
            Print("not sorting")
        end
    elseif action == "preview" then
        PreviewNow()
    elseif action == "probe" then
        Probe()
    elseif action == "on" or action == "off" then
        Set("enabled", action == "on")
        Print("Clean Up button override " .. action)
    elseif TOGGLES[action] then
        local section = TOGGLES[action]
        Set(section.setting, not db[section.setting])
        Print(section.desc .. ": " .. EspiUtils.OnOff(db[section.setting]))
    elseif action == "debug" then
        Set("debug", not db.debug)
        Print("debug " .. EspiUtils.OnOff(db.debug))
    elseif action == "log" then
        local log = db.log
        if #log == 0 then Print("log is empty") end
        for i = math.max(1, #log - LOG_SHOW + 1), #log do Print(log[i]) end
    else
        if action ~= "" and action ~= "help" then Print(("unknown command '%s'"):format(action)) end
        Print(("override %s, debug %s"):format(EspiUtils.OnOff(db.enabled), EspiUtils.OnOff(db.debug)))
        for _, line in ipairs(HELP) do Print(line) end
    end
end
