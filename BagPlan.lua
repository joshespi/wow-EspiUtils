-- Section order, the sort comparison and the move planners for the bag sort, and where a section
-- dragged on the settings page lands. No game API and no saved settings: everything comes in as an
-- argument. Loads before the other bag files (see the TOC).

local _, EspiUtils = ...

-- Sections ------------------------------------------------------------------

-- Section indices determine layout order. Pinned sections go in the last slots.
-- New sections take the next index: saved orders store these numbers.
local HEARTH, CAMPING, TOOLS, SETGEAR, TOYGEAR, HEIRLOOM, OTHER, BOE, CONJURED, JUNK, BOUND, QUEST =
    1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12

-- setting: the on/off key in the saved settings; command: the /espiutils bags word that toggles it;
-- desc: what it does, for that command's reply.
local SECTIONS = {
    [HEARTH] = { name = "Hearthstone", setting = "hearthFirst", command = "hearth", desc = "Hearthstone group",
        tip = "The standard Hearthstone gets its own group." },
    [CAMPING] = { name = "Camping", setting = "camping", command = "camping", desc = "camping items in their own section" },
    [TOOLS] = { name = "Tools", setting = "tools", command = "tools", desc = "tools in their own section" },
    [SETGEAR] = { name = "Equipment Sets", setting = "setGear", command = "sets", desc = "equipment-set gear grouped together" },
    [TOYGEAR] = { name = "Use-Effect Gear", setting = "toyGear", command = "toys", desc = "use-effect gear sorted like a toy",
        tip = "Group gear kept for its Use effect, like guild teleport cloaks." },
    [HEIRLOOM] = { name = "Heirlooms", setting = "heirloom", command = "heirloom", desc = "heirlooms in their own section" },
    [OTHER] = { name = "Other" },
    [BOE] = { name = "Tradeable Gear" },
    [CONJURED] = { name = "Conjured", setting = "conjured", command = "conjured", desc = "conjured items in their own group" },
    [JUNK] = { name = "Junk", setting = "junk", command = "junk", desc = "grey items in their own group" },
    [BOUND] = { name = "Bound Gear", setting = "splitBound", command = "bound", desc = "bound gear separate from tradeable gear",
        tip = "Off groups bound and tradeable gear together." },
    [QUEST] = { name = "Quest Items", setting = "questItems", command = "quest", desc = "quest items in their own group",
        tip = "Off sorts quest items in Other." },
}

local SIDES = { "top", "bottom" }

-- Section order -------------------------------------------------------------

local function DefaultOrder(pin)
    local order = { top = {}, bottom = {} }
    for section in ipairs(SECTIONS) do
        local side = pin and section >= CONJURED and section <= BOUND and "bottom" or "top"
        table.insert(order[side], section)
    end
    return order
end

-- Returns true when every entry is a known, unique section. Also appends
-- sections missing from the saved order (added in a later version) to the top,
-- and returns them as a set.
local function NormalizeOrder(order)
    if type(order) ~= "table" then return false end
    local seen = {}
    for _, side in ipairs(SIDES) do
        local list = order[side]
        if type(list) ~= "table" then return false end
        local count = 0
        for _ in pairs(list) do count = count + 1 end
        if count ~= #list then return false end -- holes or stray keys
        for _, section in ipairs(list) do
            if type(section) ~= "number" or not SECTIONS[section] or seen[section] then return false end
            seen[section] = true
        end
    end
    local added = {}
    for section in ipairs(SECTIONS) do
        if not seen[section] then
            table.insert(order.top, section)
            added[section] = true
        end
    end
    return true, added
end

local function FindSection(order, section)
    for _, side in ipairs(SIDES) do
        for index, id in ipairs(order[side]) do
            if id == section then return side, index end
        end
    end
end

local function MoveSection(order, section, side, index)
    local from, at = FindSection(order, section)
    if not from then return end
    table.remove(order[from], at)
    table.insert(order[side], index, section)
end

local function SortLayout(order)
    local layout = { rank = {}, bottom = {} }
    local rank = 0
    for _, side in ipairs(SIDES) do
        for _, section in ipairs(order[side]) do
            rank = rank + 1
            layout.rank[section] = rank
            layout.bottom[section] = side == "bottom"
        end
    end
    return layout
end

-- Comparison ----------------------------------------------------------------

-- What a slot holds, as text to compare; "" when empty. Items with the same key are
-- interchangeable.
local function Key(link, count) return link .. ":" .. count end

local function Compare(a, b, rank)
    if a.section ~= b.section then
        if rank then return rank[a.section] < rank[b.section] end
        return a.section < b.section
    end
    if a.reqLevel ~= b.reqLevel then return a.reqLevel < b.reqLevel end
    if a.setRank ~= b.setRank then return a.setRank < b.setRank end
    if a.slotOrder ~= b.slotOrder then return a.slotOrder < b.slotOrder end
    if a.classID ~= b.classID then return a.classID < b.classID end
    if a.subClassID ~= b.subClassID then return a.subClassID < b.subClassID end
    if a.quality ~= b.quality then return a.quality > b.quality end
    if a.ilvl ~= b.ilvl then return a.ilvl > b.ilvl end
    if a.name ~= b.name then return a.name < b.name end
    if a.itemID ~= b.itemID then return a.itemID < b.itemID end
    if a.count ~= b.count then return a.count > b.count end
    return a.link < b.link -- equal link and count means equal key: interchangeable
end

-- Desired layout ------------------------------------------------------------

-- des[i] is the record that belongs at position i; nil means empty
local function BuildDesired(region, recs, layout)
    local list = {}
    for i = 1, region.n do
        if recs[i] then list[#list + 1] = recs[i] end
    end
    local rank = region.general and layout.rank
    table.sort(list, function(a, b) return Compare(a, b, rank) end)

    local head, tail = {}, {}
    for _, r in ipairs(list) do
        local t = region.general and layout.bottom[r.section] and tail or head
        t[#t + 1] = r
    end
    local des, base = {}, region.n - #tail
    for k, r in ipairs(head) do des[k] = r end
    for k, r in ipairs(tail) do des[base + k] = r end
    return des
end

-- Planners ------------------------------------------------------------------

-- The planners below only plan; BagSort.lua sends the moves. Each adds moves { from = slot,
-- to = slot, amount = split size or nil, fromKey, toKey = the keys the two slots should hold
-- afterwards } to a list, touching a slot at most once. recs holds a region's records by
-- position, as Scan returns them; snaps holds the recs of each region.

-- Adds the region's unlocked partial stacks to groups, one group per link; order lists the groups
-- as first seen. By link, not itemID: the same item with different links may not stack.
local function AddPartials(groups, order, region, recs)
    for i = 1, region.n do
        local r = recs[i]
        if r and not r.locked and r.maxStack and r.count < r.maxStack then
            local g = groups[r.link]
            if not g then
                g = {}
                groups[r.link] = g
                order[#order + 1] = g
            end
            g[#g + 1] = { region = region, slot = region.slots[i], rec = r }
        end
    end
end

-- The stack to pick up (the latest that can go there) and the one to top up (the earliest that can
-- take another). Skips pairs the game refused, and those allowed(from, to), when given, rules out.
local function PickPair(g, tried, allowed)
    for a = 1, #g - 1 do
        local to = g[a]
        local refused = tried[to.slot]
        for b = #g, a + 1, -1 do
            local from = g[b]
            if not (refused and refused[from.slot]) and (not allowed or allowed(from, to)) then
                return from, to
            end
        end
    end
end

-- The move that tops up the stack to with the stack from, both of the same item. When it picks up a
-- whole stack from another region, undo is the move that swaps the two back, for when the game
-- swaps them instead of merging.
local function MergeMove(from, to)
    local a, b = from.rec, to.rec
    local sent = math.min(a.count, b.maxStack - b.count)
    local left = a.count - sent
    return { from = from.slot, to = to.slot, amount = left > 0 and sent or nil,
        fromKey = left > 0 and Key(a.link, left) or "", toKey = Key(b.link, b.count + sent),
        undo = left == 0 and from.region ~= to.region
            and { from = to.slot, to = from.slot, fromKey = b.key, toKey = a.key } or nil }
end

-- one merge per group
local function PlanPairs(order, tried, plan, allowed)
    for _, g in ipairs(order) do
        local from, to = PickPair(g, tried, allowed)
        if from then plan[#plan + 1] = MergeMove(from, to) end
    end
end

-- Plans one merge per item. tried[to][from] marks the slot pairs the game refused.
local function PlanMerges(region, recs, tried, plan)
    local groups, order = {}, {}
    AddPartials(groups, order, region, recs)
    PlanPairs(order, tried, plan)
end

-- Two mergeOnly regions leave each other alone. region.accepts(slot), when set, says whether an
-- item from another region may go there.
local function CanCross(from, to)
    return from.region ~= to.region and not (from.region.mergeOnly and to.region.mergeOnly)
        and (not to.region.accepts or to.region.accepts(from.slot))
end

-- region.mergeRank: partial stacks go to the region with the lowest. Special: takes certain items only.
local RANK = { BANK_SPECIAL = 1, BANK = 2, SPECIAL = 3, GENERAL = 4 }

-- Plans one merge per item between regions, for once PlanMerges has nothing left inside them.
-- Stacks go to the region with the lowest mergeRank; equal ranks go by region order.
local function PlanCrossMerges(regions, snaps, tried, plan)
    local groups, order = {}, {}
    for rank = RANK.BANK_SPECIAL, RANK.GENERAL do
        for i, region in ipairs(regions) do
            if region.mergeRank == rank then AddPartials(groups, order, region, snaps[i]) end
        end
    end
    PlanPairs(order, tried, plan, CanCross)
end

-- Per key, the unlocked slots holding it that aren't already where they belong, in slot order.
local function Sources(region, recs, des)
    local byKey = {}
    for j = 1, region.n do
        local src, target = recs[j], des[j]
        if src and not src.locked and not (target and target.key == src.key) then
            local list = byKey[src.key]
            if not list then
                list = { next = 1 }
                byKey[src.key] = list
            end
            list[#list + 1] = j
        end
    end
    return byKey
end

-- the first unused slot from Sources holding key
local function TakeSource(sources, used, key)
    local list = sources[key]
    if not list then return end
    while list.next <= #list do
        local j = list[list.next]
        list.next = list.next + 1
        if not used[j] then return j end
    end
end

-- Plans the swaps that put each wrong position right. Returns how many locked items are out of
-- place.
-- Swaps keep the region's set of records, so its desired layout is kept until a merge, a fill
-- or an outside change (BagSort.lua clears region.des).
local function PlanOrder(region, recs, layout, plan)
    region.des = region.des or BuildDesired(region, recs, layout)
    local des = region.des
    local sources = Sources(region, recs, des)
    local used, stuck = {}, 0
    for i = 1, region.n do
        local want, have = des[i], recs[i]
        local wrong = not (want and have and want.key == have.key)
        if have and have.locked and wrong then
            stuck = stuck + 1
        elseif want and wrong and not used[i] then
            local j = TakeSource(sources, used, want.key)
            if j then
                plan[#plan + 1] = { from = region.slots[j], to = region.slots[i],
                    fromKey = have and have.key or "", toKey = want.key,
                    fromIndex = j, toIndex = i, want = want, have = have }
                used[i], used[j] = true, true
            end
        end
    end
    return stuck
end

-- does the item belong in this special bag? Profession bags (family ~= 0) take their own item
-- types; a family-less reagent bag takes crafting reagents
local function FitsBag(region, r)
    -- keep camping items at the front of the general bags. One already in a special bag stays put:
    -- this pass only fills special bags, it never empties them
    if r.section == CAMPING then return false end
    -- a bag's own family says what it holds, not where it goes
    if r.isBag then return false end
    if region.family ~= 0 then
        return bit.band(r.family, region.family) ~= 0
    end
    return region.reagent and r.reagent
end

-- Plans moves from the general bags into free slots of a reagent or profession bag the item fits
-- (like Blizzard's sort); the merge and order passes then work inside that bag. Each source slot
-- is tried once per item and sort, so an item the bag refuses can't loop: fillTried holds the
-- ids of the moves already sent.
local function PlanFills(regions, snaps, fillTried, plan)
    -- only the first region is a source: the general bags, or the bank's plain bags or first tab
    local general, gsnap = regions[1], snaps[1]
    if not general.general then return end

    local planned = {} -- general positions already in this plan, for another special bag
    for ri = 2, #regions do
        local special, rsnap, free = regions[ri], snaps[ri], 1
        -- other bank tabs, and regions only merged with, take no new items
        for i = 1, (special.general or special.mergeOnly) and 0 or general.n do
            local r = gsnap[i]
            if r and not r.locked and not planned[i] and FitsBag(special, r) then
                local s = general.slots[i]
                -- Numeric: no string garbage per candidate every step. itemIDs stay well under
                -- 1e7, and the product fits a double exactly.
                local id = (s.bag * 1000 + s.slot) * 1e7 + r.itemID
                if not fillTried[id] then
                    while free <= special.n and rsnap[free] do free = free + 1 end
                    if free > special.n then break end
                    plan[#plan + 1] = { from = s, to = special.slots[free], id = id,
                        fromKey = "", toKey = r.key }
                    planned[i] = true
                    free = free + 1
                end
            end
        end
    end
end

-- Options list --------------------------------------------------------------

-- Where a section dragged in the Bag Rules list would land. offset is the cursor's distance
-- below the list's top. order[side] lists a side's sections, groups[side] has that group's start
-- and finish offsets, and sizes has the list's row, header and gap heights. Returns the side, the
-- index there with the dragged section left out, and the offset for the drop marker.
local function BagDropPosition(offset, dragged, sides, order, groups, sizes)
    for position, side in ipairs(sides) do
        local group = groups[side]
        -- the gap between groups belongs to the group above; the last takes the rest
        if offset >= group.start and (offset <= group.finish + sizes.gap or position == #sides) then
            local index = 1
            for slot, section in ipairs(order[side]) do
                local rowTop = group.start + sizes.header + (slot - 1) * sizes.row
                if section ~= dragged then
                    if offset < rowTop + sizes.row / 2 then return side, index, rowTop end
                    index = index + 1
                end
            end
            local line = #order[side] > 0 and group.finish or group.start + sizes.header
            return side, index, line
        end
    end
end

EspiUtils.BagPlan = {
    -- section numbers by name
    ID = {
        HEARTH = HEARTH, CAMPING = CAMPING, TOOLS = TOOLS, SETGEAR = SETGEAR, TOYGEAR = TOYGEAR,
        HEIRLOOM = HEIRLOOM, OTHER = OTHER, BOE = BOE, CONJURED = CONJURED, JUNK = JUNK,
        BOUND = BOUND, QUEST = QUEST,
    },
    SECTIONS = SECTIONS,
    SIDES = SIDES,
    RANK = RANK,
    DefaultOrder = DefaultOrder,
    NormalizeOrder = NormalizeOrder,
    FindSection = FindSection,
    MoveSection = MoveSection,
    SortLayout = SortLayout,
    BagDropPosition = BagDropPosition,
    Key = Key,
    BuildDesired = BuildDesired,
    PlanMerges = PlanMerges,
    PlanCrossMerges = PlanCrossMerges,
    PlanFills = PlanFills,
    PlanOrder = PlanOrder,
}
