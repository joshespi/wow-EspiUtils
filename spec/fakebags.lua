-- A fake of the client's bags for the bag sort specs. Loaded with require("fakebags").
--
--   local bags = fakebags.New({ slots = { [0] = 16, [1] = 8 } })
--   bags:Define(101, { name = "Apple", maxStack = 20 })
--   bags:Put(0, 3, 101, 5)
--   bags:Install()      -- sets the WoW globals; save fakebags.GLOBALS first
--   ... load the addon, start a sort ...
--   bags:Run()          -- ticks until no timer is left
--   bags:Show(0)        -- "101x5 - - ..."
--
-- Like the client, a drop doesn't change the slots at once: both stay locked with their old
-- contents until the drop lands, opts.lockTicks ticks later. A locked slot ignores pickups and
-- drops. An item on the cursor stays in its slot, locked, until it is dropped.
--
-- With opts.combined the client shows the combined backpack. Its item buttons are in
-- bags.buttons, laid out as Blizzard's ContainerFrame.lua does it; a spec may move them
-- (top, left) or drop some to stand in for another layout.

local M = {}

local Bags = {}
Bags.__index = Bags

M.TICK = 0.05 -- seconds per tick, the sort's own step interval
M.REAGENT_BAG = 5
M.BANKER = 8
M.ACCOUNT_BANKER = 68
M.BUILD = 120000 -- the interface number GetBuildInfo reports

local COLUMNS = 10      -- combined backpack columns
local BUTTON_PITCH = 42 -- a 37px item button and 5px spacing

M.GLOBALS = { "BagItemAutoSortButton", "BankPanel", "C_AddOns", "C_Bank", "C_Container", "C_EquipmentSet", "C_Item", "C_Secrets",
    "C_Timer", "C_TooltipInfo", "ClearCursor", "ContainerFrameCombinedBags", "ContainerFrameSettingsManager",
    "ContainerFrame_GetContainerNumSlots", "CreateFrame", "Enum", "EventUtil", "GameTooltip", "GetBuildInfo",
    "GetContainerNumSlots", "GetCursorInfo", "GetItemFamily", "GetTime", "ITEM_CONJURED", "InCombatLockdown", "IsShiftKeyDown",
    "ItemLocation", "NUM_BAG_FRAMES", "NUM_TOTAL_BAG_FRAMES", "OpenAllBags",
    "PlaySound", "SOUNDKIT", "UnitClass",
    "UnitClassBase", "bit", "date", "debugprofilestop", "geterrorhandler", "issecretvalue" }

-- Lua 5.4 has no bit library.
local function Band(a, b)
    local result, place = 0, 1
    while a > 0 and b > 0 do
        if a % 2 == 1 and b % 2 == 1 then result = result + place end
        a, b, place = math.floor(a / 2), math.floor(b / 2), place * 2
    end
    return result
end

-- opts:
--   slots: { [bag] = slot count }.
--   families: { [bag] = item family } for profession bags.
--   ignored: { [bag] = true } for "Ignore this bag".
--   noReagentBag: the client has no Enum.BagIndex.ReagentBag.
--   lockTicks: ticks until a drop lands and unlocks its slots (default 1; math.huge: never).
--   refusal: how a special bag turns an item down. "cursor" (default) leaves it on the cursor,
--     "server" takes the drop, locks both slots, then changes nothing.
--   noEvents: BAG_UPDATE_DELAYED never fires.
--   sets: { { name, spec }, ... } equipment sets, by set ID.
--   combined: the client uses the combined backpack, open unless closed is set.
--   closed: the combined backpack starts closed, with no buttons until OpenAllBags.
--   bankTabs: { [bank type] = { bag, ... } } the bank's tabs, whose sizes are in slots. The bank
--     starts closed; see OpenBank.
--   bankIgnored: { [bag] = true } for tabs left out of Clean Up.
--   bankGrid: the bank holds bags and shows them as one grid (WoW Forever).
--   bankRefuses: { [itemID] = true } items the game doesn't allow in the bank.
--   refundable: { [itemID] = true } items that can still be refunded.
function M.New(opts)
    local self = setmetatable({}, Bags)
    self.opts = opts
    self.lockTicks = opts.lockTicks or 1
    self.defs, self.contents, self.pending = {}, {}, {}
    self.timers, self.frames = {}, {}
    self.time, self.tick = 100, 0
    self.drops = 0      -- drops sent on another slot, refused ones included
    self.refusals = 0   -- the drops a special bag turned down
    self.perTick = {}   -- drops of each tick that sent any, in order
    self.links = {}     -- link -> the last item put with it
    self.bank = {}      -- itemID -> count deposited
    self.errors = {}    -- what the addon passed to geterrorhandler()
    self.combat, self.shift = false, false
    self.buttons, self.shown = {}, false
    self.opened = 0 -- OpenAllBags calls
    for bag in pairs(opts.slots) do self.contents[bag] = {} end
    self.isBank = {}
    for _, tabs in pairs(opts.bankTabs or {}) do
        for _, bag in ipairs(tabs) do self.isBank[bag] = true end
    end
    return self
end

-- Items ------------------------------------------------------------------------------------

-- def: name, maxStack (1), classID (15, miscellaneous), subClassID, equipLoc, quality (1), ilvl,
-- minLevel (0, the level needed to equip it),
-- bindType, reagent, family, quest, conjured, refused (special bags turn it down although it
-- looks like it fits), noMerge (its stacks swap instead of merging), infoAt and tooltipAt (the tick its item data and tooltip load; math.huge:
-- never. Until infoAt its name, quality, stack size, item level and family read as nil).
function Bags:Define(id, def)
    self.defs[id] = def
end

-- Puts an item in a slot from outside the sort; no id empties it.
-- extra: bound, set (names of its equipment sets, as the client lists them), locked (by trade or
-- mail: until cleared), warbound (until equipped), link,
-- minLevel (this copy's own, with its own link).
function Bags:Put(bag, slot, id, count, extra)
    assert(slot <= self.opts.slots[bag], "no such slot")
    assert(not self:Busy(bag, slot), "the slot has a move under way")
    if not id then
        self.contents[bag][slot] = nil
        return
    end
    assert(self.defs[id], "undefined item")
    local item = { id = id, count = count or 1, link = "item:" .. id }
    for k, v in pairs(extra or {}) do item[k] = v end
    self.contents[bag][slot] = item
    self.links[item.link] = item
end

-- Fills a bag from slot 1. Each entry is an itemID, { id, count, extra }, or false for an empty slot.
function Bags:Fill(bag, list)
    for slot, entry in ipairs(list) do
        if type(entry) == "table" then
            self:Put(bag, slot, entry[1], entry[2], entry[3])
        elseif entry then
            self:Put(bag, slot, entry)
        end
    end
end

-- A bag as text, one word per slot: "101" one item, "101x5" a stack, "-" empty.
function Bags:Show(bag)
    local words = {}
    for slot = 1, self.opts.slots[bag] do
        local item = self.contents[bag][slot]
        words[slot] = not item and "-" or item.count == 1 and tostring(item.id) or item.id .. "x" .. item.count
    end
    return table.concat(words, " ")
end

-- itemID -> how many the bags hold
function Bags:Totals()
    local totals = {}
    for _, slots in pairs(self.contents) do
        for _, item in pairs(slots) do totals[item.id] = (totals[item.id] or 0) + item.count end
    end
    return totals
end

function Bags:Loaded(id) return self.tick >= (self.defs[id].infoAt or 0) end

-- Moves ------------------------------------------------------------------------------------

-- the drop under way that involves the slot
function Bags:Busy(bag, slot)
    for _, op in ipairs(self.pending) do
        for _, s in ipairs(op.slots) do
            if s[1] == bag and s[2] == slot then return op end
        end
    end
end

function Bags:Locked(bag, slot)
    local item, cursor = self.contents[bag][slot], self.cursor
    return (item and item.locked) or (cursor and cursor.bag == bag and cursor.slot == slot)
        or self:Busy(bag, slot) ~= nil
end

function Bags:Accepts(bag, item)
    local def, family = self.defs[item.id], self.opts.families and self.opts.families[bag] or 0
    if family ~= 0 then return not def.refused and Band(def.family or 0, family) ~= 0 end
    if bag == M.REAGENT_BAG then return not def.refused and def.reagent == true end
    return true
end

-- Locks slots until the drop lands; land then changes the contents.
function Bags:Send(slots, land)
    self.pending[#self.pending + 1] = { slots = slots, at = self.tick + self.lockTicks, land = land }
end

-- a closed bank's slots read as empty
function Bags:Reachable(bag) return self.bankType ~= nil or not self.isBank[bag] end

function Bags:PickUp(bag, slot, amount)
    local item = self:Reachable(bag) and self.contents[bag][slot]
    if self.cursor or not item or self:Locked(bag, slot) then return end
    if amount and amount > item.count then return end
    self.cursor = { bag = bag, slot = slot, item = item, count = amount or item.count }
end

function Bags:Drop(bag, slot)
    local c = self.cursor
    if c.bag == bag and c.slot == slot then
        self.cursor = nil
        return
    end
    self.drops = self.drops + 1
    self.sent = (self.sent or 0) + 1
    if self:Locked(bag, slot) then return end
    local from, to = self.contents[c.bag], self.contents[bag]
    local target, split = to[slot], c.count < c.item.count
    local slots = { { c.bag, c.slot }, { bag, slot } }

    if not self:Accepts(bag, c.item) then
        self.refusals = self.refusals + 1
        if self.opts.refusal == "server" then
            self.cursor = nil
            self:Send(slots, function() end)
        end
        return
    end

    local land
    local def = self.defs[c.item.id]
    local max = def.maxStack or 1
    if target and not def.noMerge and target.link == c.item.link and target.count < max and c.item.count < max then
        -- merge up to the max stack; the rest stays in the source slot
        local amount = math.min(c.count, max - target.count)
        land = function()
            target.count = target.count + amount
            c.item.count = c.item.count - amount
            if c.item.count == 0 then from[c.slot] = nil end
        end
    elseif not target and split then
        land = function()
            local part = {}
            for k, v in pairs(c.item) do part[k] = v end
            part.count, c.item.count = c.count, c.item.count - c.count
            to[slot] = part
        end
    elseif split or (target and not self:Accepts(c.bag, target)) then
        return -- part of a stack can't swap, and neither can an item its new bag won't hold
    else
        land = function() from[c.slot], to[slot] = target, c.item end
    end
    self.cursor = nil
    self:Send(slots, land)
end

-- Time -------------------------------------------------------------------------------------

function Bags:AddTimer(delay, fn, every)
    local timer = { due = self.time + delay, fn = fn, every = every }
    function timer.Cancel() timer.cancelled = true end
    self.timers[#self.timers + 1] = timer
    return timer
end

-- One tick: time passes, due drops land, then due timers run.
function Bags:Tick()
    self.tick, self.time, self.sent = self.tick + 1, self.time + M.TICK, 0
    local waiting, landed = {}, {}
    for _, op in ipairs(self.pending) do
        local list = op.at <= self.tick and landed or waiting
        list[#list + 1] = op
    end
    self.pending = waiting
    for _, op in ipairs(landed) do op.land() end
    if #landed > 0 and not self.opts.noEvents then self:Fire("BAG_UPDATE_DELAYED") end

    local due = self.timers
    self.timers = {}
    for _, timer in ipairs(due) do
        if not timer.cancelled and timer.due <= self.time + 1e-6 then
            timer.fn()
            timer.due = self.time + (timer.every or 0)
            if not timer.every then timer.cancelled = true end
        end
        if not timer.cancelled then self.timers[#self.timers + 1] = timer end
    end
    if self.sent > 0 then self.perTick[#self.perTick + 1] = self.sent end
end

function Bags:Idle()
    for _, timer in ipairs(self.timers) do
        if not timer.cancelled then return false end
    end
    return true
end

-- Ticks until no timer is left. Fails when they never end or the addon raised an error.
-- eachTick (optional) runs after every tick.
function Bags:Run(eachTick)
    local ticks = 0
    while not self:Idle() do
        ticks = ticks + 1
        assert(ticks <= 5000, "the sort never ended")
        self:Tick()
        if eachTick then eachTick(ticks) end
    end
    assert(#self.errors == 0, self.errors[1])
    return ticks
end

-- The most drops any tick sent.
function Bags:MostPerTick()
    local most = 0
    for _, n in ipairs(self.perTick) do most = math.max(most, n) end
    return most
end

-- Combined backpack --------------------------------------------------------------------------

-- Like the client: buttons are made for bags 4 down to 0 (never the reagent bag), each from its
-- last slot to its first, and fill a grid from the bottom right leftwards, then upwards. So the
-- top row is the partial one, right-aligned, and it starts at the backpack's first slot.
function Bags:OpenCombined()
    self.shown, self.buttons = true, {}
    for bag = _G.NUM_BAG_FRAMES, 0, -1 do
        for slot = self.opts.slots[bag] or 0, 1, -1 do
            local k = #self.buttons
            local button = { bag = bag, slot = slot,
                left = (COLUMNS - 1 - k % COLUMNS) * BUTTON_PITCH,
                top = 100 + math.floor(k / COLUMNS) * BUTTON_PITCH }
            function button.GetBagID() return button.bag end
            function button.GetID() return button.slot end
            function button.GetTop() return button.top end
            function button.GetLeft() return button.left end
            self.buttons[k + 1] = button
        end
    end
end

function Bags:Button(bag, slot)
    for _, button in ipairs(self.buttons) do
        if button.bag == bag and button.slot == slot then return button end
    end
end

function Bags:InstallCombined()
    _G.ContainerFrameSettingsManager = { IsUsingCombinedBags = function() return true end }
    _G.ContainerFrameCombinedBags = {
        IsShown = function() return self.shown end,
        EnumerateValidItems = function() return ipairs(self.buttons) end,
    }
    _G.OpenAllBags = function()
        self.opened = self.opened + 1
        if not self.shown then self:OpenCombined() end
    end
    if not self.opts.closed then self:OpenCombined() end
end

-- Frames and events ------------------------------------------------------------------------

function Bags:NewFrame()
    local frame = { events = {}, scripts = {} }
    function frame.RegisterEvent(_, event) frame.events[event] = true end
    function frame.UnregisterEvent(_, event) frame.events[event] = nil end
    function frame.SetScript(_, name, fn) frame.scripts[name] = fn end
    function frame.GetScript(_, name) return frame.scripts[name] end
    function frame.HookScript(_, name, fn)
        local old = frame.scripts[name]
        frame.scripts[name] = function(...)
            if old then old(...) end
            fn(...)
        end
    end
    self.frames[#self.frames + 1] = frame
    return frame
end

-- Sends an event to every frame registered for it.
function Bags:Fire(event, ...)
    for _, frame in ipairs(self.frames) do
        if frame.events[event] then frame.scripts.OnEvent(frame, event, ...) end
    end
end

-- Clicks the Clean Up button (bags.button, made by Install).
function Bags:Click() self.button.scripts.OnClick(self.button, "LeftButton") end

-- Bank -------------------------------------------------------------------------------------

function Bags:OpenBank(bankType)
    self.bankType = bankType or 0
    self:Fire("PLAYER_INTERACTION_MANAGER_FRAME_SHOW", M.BANKER)
end

function Bags:CloseBank()
    self.bankType = nil
    self:Fire("PLAYER_INTERACTION_MANAGER_FRAME_HIDE", M.BANKER)
    self:Fire("BANKFRAME_CLOSED")
end

function Bags:ClickBank() self.bankButton.scripts.OnClick(self.bankButton, "LeftButton") end

function Bags:InstallBank()
    local opts = self.opts
    self.bankButton, self.blizzardBankSorts = self:NewFrame(), 0
    self.bankButton.scripts.OnClick = function() self.blizzardBankSorts = self.blizzardBankSorts + 1 end
    _G.BankPanel = {
        AutoSortButton = self.bankButton,
        IsVisible = function() return self.bankType ~= nil end,
        GetActiveBankType = function() return self.bankType end,
    }
    _G.C_Bank = {
        CanUseBank = function() return self.bankType ~= nil end,
        ShouldUsePlayerBagsInBank = function() return opts.bankGrid == true end,
        IsItemAllowedInBankType = function(_, loc)
            local item = self.contents[loc.bag][loc.slot]
            return not (opts.bankRefuses and opts.bankRefuses[item.id])
        end,
        FetchPurchasedBankTabData = function(bankType)
            local data = {}
            for i, bag in ipairs(opts.bankTabs[bankType] or {}) do
                data[i] = { ID = bag, depositFlags = opts.bankIgnored and opts.bankIgnored[bag] and 3 or 2 }
            end
            return data
        end,
    }
end

-- Globals ----------------------------------------------------------------------------------

local function SlotOf(bags, bag, slot)
    return bags.contents[bag] and bags:Reachable(bag) and bags.contents[bag][slot] or nil
end

function Bags:InstallContainer()
    local opts = self.opts
    _G.C_Container = {
        GetContainerNumSlots = function(bag) return opts.slots[bag] or 0 end,
        GetContainerNumFreeSlots = function(bag)
            local free = 0
            for slot = 1, opts.slots[bag] or 0 do
                if not self.contents[bag][slot] then free = free + 1 end
            end
            return free, opts.families and opts.families[bag] or 0
        end,
        GetBackpackAutosortDisabled = function() return opts.ignored ~= nil and opts.ignored[0] == true end,
        GetBagSlotFlag = function(bag) return opts.ignored ~= nil and opts.ignored[bag] == true end,
        GetContainerItemInfo = function(bag, slot)
            local item = SlotOf(self, bag, slot)
            if not item then return nil end
            local def, loaded = self.defs[item.id], self:Loaded(item.id)
            return { itemID = item.id, stackCount = item.count, hyperlink = item.link,
                itemName = loaded and def.name or nil, quality = loaded and (def.quality or 1) or nil,
                isLocked = self:Locked(bag, slot) and true or false, isBound = item.bound == true }
        end,
        GetContainerItemQuestInfo = function(bag, slot)
            local item = SlotOf(self, bag, slot)
            return { isQuestItem = item ~= nil and self.defs[item.id].quest == true }
        end,
        GetContainerItemEquipmentSetInfo = function(bag, slot)
            local item = SlotOf(self, bag, slot)
            return item ~= nil and item.set ~= nil, item and item.set
        end,
        PickupContainerItem = function(bag, slot)
            if self.cursor then self:Drop(bag, slot) else self:PickUp(bag, slot) end
        end,
        SplitContainerItem = function(bag, slot, amount) self:PickUp(bag, slot, amount) end,
        -- At a bank: the stack goes to the bank once it lands.
        UseContainerItem = function(bag, slot)
            local item = SlotOf(self, bag, slot)
            if not item or self:Locked(bag, slot) then return end
            self:Send({ { bag, slot } }, function()
                self.contents[bag][slot] = nil
                self.bank[item.id] = (self.bank[item.id] or 0) + item.count
            end)
        end,
    }
end

function Bags:InstallItems()
    -- fn(def) once the item's data has loaded, nil before
    local function WhenLoaded(fn)
        return function(id)
            if self:Loaded(id) then return fn(self.defs[id]) end
        end
    end
    _G.C_Item = {
        GetItemInfoInstant = function(id)
            local def = self.defs[id]
            return id, "", "", def.equipLoc or "", 0, def.classID or 15, def.subClassID or 0
        end,
        -- by itemID or link
        GetItemInfo = function(ref)
            local item = self.links[ref]
            local id = item and item.id or ref
            if not self:Loaded(id) then return nil end
            local def = self.defs[id]
            local minLevel = item and item.minLevel or def.minLevel or 0
            return def.name, nil, def.quality or 1, def.ilvl or 1, minLevel, "", "", def.maxStack or 1,
                def.equipLoc or "", 0, 0, def.classID or 15, def.subClassID or 0, def.bindType or 0, 0, nil,
                def.reagent == true
        end,
        GetItemMaxStackSizeByID = WhenLoaded(function(def) return def.maxStack or 1 end),
        GetItemFamily = WhenLoaded(function(def) return def.family or 0 end),
        GetCurrentItemLevel = function(loc)
            local item = SlotOf(self, loc.bag, loc.slot)
            return item and self:Loaded(item.id) and (self.defs[item.id].ilvl or 1) or nil
        end,
        CanBeRefunded = function(loc)
            local item = SlotOf(self, loc.bag, loc.slot)
            return item ~= nil and self.opts.refundable ~= nil and self.opts.refundable[item.id] == true
        end,
        IsBoundToAccountUntilEquip = function(loc)
            local item = SlotOf(self, loc.bag, loc.slot)
            return item ~= nil and item.warbound == true
        end,
    }
    _G.ItemLocation = {
        CreateEmpty = function()
            return { SetBagAndSlot = function(loc, bag, slot) loc.bag, loc.slot = bag, slot end }
        end,
    }
    _G.ITEM_CONJURED = "Conjured Item"
    _G.C_TooltipInfo = {
        GetBagItem = function(bag, slot)
            local item = SlotOf(self, bag, slot)
            local def = item and self.defs[item.id]
            if not def or self.tick < (def.tooltipAt or 0) then return nil end
            local lines = { { leftText = def.name } }
            if def.conjured then lines[2] = { leftText = _G.ITEM_CONJURED } end
            return { lines = lines }
        end,
    }
    local sets = self.opts.sets or {}
    _G.C_EquipmentSet = {
        GetEquipmentSetIDs = function()
            local ids = {}
            for id in ipairs(sets) do ids[id] = id end
            return ids
        end,
        GetEquipmentSetInfo = function(id) return sets[id][1] end,
        GetEquipmentSetAssignedSpec = function(id) return sets[id][2] end,
    }
end

-- Sets every global in M.GLOBALS; the ones left nil are optional APIs the sort does without.
function Bags:Install()
    for _, name in ipairs(M.GLOBALS) do _G[name] = nil end
    _G.Enum = {
        BagIndex = { Backpack = 0, ReagentBag = not self.opts.noReagentBag and M.REAGENT_BAG or nil },
        BagSlotFlags = { DisableAutoSort = 1 },
        BankType = { Character = 0, Account = 2 },
        ItemBind = { ToWoWAccount = 7, ToBnetAccount = 8, ToBnetAccountUntilEquipped = 9 },
        ItemClass = { Consumable = 0, Container = 1, Weapon = 2, Armor = 4, Questitem = 12, Miscellaneous = 15, Profession = 19 },
        ItemQuality = { Poor = 0, Common = 1, Heirloom = 7 },
        ItemWeaponSubclass = { Fishingpole = 20 },
        PlayerInteractionType = { Banker = M.BANKER, AccountBanker = M.ACCOUNT_BANKER },
    }
    _G.NUM_BAG_FRAMES = 4
    _G.bit = { band = Band }
    _G.UnitClass = function() return "Warrior", "WARRIOR" end
    _G.CreateFrame = function() return self:NewFrame() end
    _G.GetTime = function() return self.time end
    _G.GetBuildInfo = function() return "", "", "", M.BUILD end
    _G.debugprofilestop = function() return self.time * 1000 end
    _G.date = function() return "" end
    _G.geterrorhandler = function() return function(err) self.errors[#self.errors + 1] = tostring(err) end end
    _G.InCombatLockdown = function() return self.combat end
    _G.IsShiftKeyDown = function() return self.shift end
    _G.PlaySound = function() end
    _G.SOUNDKIT = { UI_BAG_SORTING_01 = 1 }
    _G.GetCursorInfo = function() if self.cursor then return "item", self.cursor.item.id end end
    _G.ClearCursor = function() self.cursor = nil end
    _G.C_Timer = {
        NewTicker = function(delay, fn) return self:AddTimer(delay, fn, delay) end,
        NewTimer = function(delay, fn) return self:AddTimer(delay, fn) end,
        After = function(delay, fn) self:AddTimer(delay, fn) end,
    }
    self:InstallContainer()
    self:InstallItems()
    if self.opts.combined then self:InstallCombined() end
    if self.opts.bankTabs then self:InstallBank() end
    if not self.opts.noButton then
        self.button = self:NewFrame()
        self.blizzardSorts = 0
        self.button.scripts.OnClick = function() self.blizzardSorts = self.blizzardSorts + 1 end
        _G.BagItemAutoSortButton = self.button
    end
end

return M
