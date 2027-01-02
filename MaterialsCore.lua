-- Pure raw-materials breakdown for Materials.lua. No WoW API: everything it reads comes in
-- through the `src` table, so it can be run with plain tables.
--
-- src = {
--     recipes   = outputItemID -> { recipeID, yield, varies, profession, reagents },
--     settings  = { useIntermediates, expandOthers },
--     profession = profession the open window reports (or nil), for recipes with none of their own known,
--     reagents  = function(recipeID) -> { { id, qty, otherRanks }, ... }, items per craft (nil: 1),
--                 whether that varies; or nil when unreadable,
--     recipeName = function(recipeID) -> string or nil,
--     owned     = function(itemID) -> count,
--     itemName  = function(itemID) -> string,
-- }
-- A reagent's otherRanks lists the item IDs of its other quality ranks, when it has any. Rows
-- and steps use id; owned items of every rank are added together.

local _, EspiUtils = ...

local MAX_DEPTH = 6
local MAX_COUNT = 9999 -- the panel's count box holds 4 digits

-- top is the recipe being expanded: its own output stays raw, or it would expand into itself.
local function Lookup(id, ctx, top)
    local src = ctx.src
    local entry = src.recipes[id]
    if not entry or entry.recipeID == top then return nil end
    if not src.settings.expandOthers and entry.profession and ctx.profession and entry.profession ~= ctx.profession then
        return nil
    end
    return entry
end

-- Adds `need` of id to the material rows (raw mats, plus intermediates used from the bags).
local function AddRaw(id, need, ctx)
    if need <= 0 then return end
    if not ctx.rawNeed[id] then
        ctx.rawNeed[id] = 0
        ctx.raw[#ctx.raw + 1] = id
    end
    ctx.rawNeed[id] = ctx.rawNeed[id] + need
end

-- Adds the other ranks of each reagent to ranks: itemID -> { [other itemID] = true }.
local function NoteRanks(ranks, reagents)
    for _, reagent in ipairs(reagents) do
        -- Most reagents have no other ranks, and this runs over every known recipe.
        if reagent.otherRanks then
            local others = ranks[reagent.id] or {}
            ranks[reagent.id] = others
            for _, other in ipairs(reagent.otherRanks) do
                if other ~= reagent.id then others[other] = true end
            end
        end
    end
end

-- The profession a recipe was indexed under; nil when it isn't in the index.
local function ProfessionOf(recipeID, recipes)
    for _, entry in pairs(recipes) do
        if entry.recipeID == recipeID then return entry.profession end
    end
end

-- How many of id are owned, its other quality ranks included.
local function Owned(id, ctx)
    local count = ctx.src.owned(id)
    for other in pairs(ctx.ranks[id] or {}) do count = count + ctx.src.owned(other) end
    return count
end

local function Expand(id, need, ctx, top, path, depth)
    local entry = depth <= MAX_DEPTH and not path[id] and Lookup(id, ctx, top)
    if not entry then
        AddRaw(id, need, ctx)
        return
    end
    if ctx.src.settings.useIntermediates then
        if ctx.pool[id] == nil then ctx.pool[id] = Owned(id, ctx) end
        local take = math.min(ctx.pool[id], need)
        ctx.pool[id] = ctx.pool[id] - take
        need = need - take
        -- Intermediates used from the bags still get a row, or they vanish from the list.
        AddRaw(id, take, ctx)
    end
    -- Leftovers of earlier crafts come next. They were never in the bags, so they get no row.
    local spare = math.min(ctx.surplus[id] or 0, need)
    need = need - spare
    ctx.surplus[id] = (ctx.surplus[id] or 0) - spare
    if need <= 0 then return end
    local crafts = math.ceil(need / entry.yield)
    ctx.surplus[id] = ctx.surplus[id] + crafts * entry.yield - need
    local step = ctx.stepOf[id]
    if not step then
        step = { id = id, crafts = 0, yield = entry.yield }
        ctx.stepOf[id] = step
        ctx.steps[#ctx.steps + 1] = step
    end
    step.crafts = step.crafts + crafts
    path[id] = true
    for _, reagent in ipairs(entry.reagents) do
        Expand(reagent.id, reagent.qty * crafts, ctx, top, path, depth + 1)
    end
    path[id] = nil
    if entry.varies then ctx.varies = true end
end

-- The craft steps (ctx.steps holds them as first needed) with each one after the steps that
-- make its reagents. Done once every entry is expanded: bags may cover a reagent's first use,
-- so its own step can turn up later than the step that needs it.
local function OrderSteps(ctx)
    local ordered, visited = {}, {}
    local function Visit(step)
        if visited[step] then return end
        visited[step] = true
        for _, reagent in ipairs(ctx.src.recipes[step.id].reagents) do
            local needed = ctx.stepOf[reagent.id]
            if needed then Visit(needed) end
        end
        ordered[#ordered + 1] = step
    end
    for _, step in ipairs(ctx.steps) do Visit(step) end
    return ordered
end

-- Name shown for a list entry: the one saved when it was added, else the live recipe name.
local function EntryName(entry, recipeName)
    return entry.name or recipeName(entry.recipeID) or ("recipe " .. entry.recipeID)
end

-- Combined breakdown of a craft list (one entry for a single recipe). entries =
-- { { recipeID, count, name, profession }, ... } (name and profession optional).
-- One pass shares the bag stock of intermediates, the leftovers of their crafts and the material
-- rows across every entry.
-- Returns { entries = { {recipeID, name, count, yield} }, raw = { {id, need, have, short, name} },
-- steps = { {id, crafts, yield} }, varies, ranks (see NoteRanks) }. Entries whose reagents
-- can't be read are left out; nil when none can be read.
local function ComputeList(src, entries)
    local ctx = {
        src = src,
        raw = {}, rawNeed = {}, steps = {}, stepOf = {}, varies = false,
        pool = {},    -- itemID -> owned intermediates not used yet
        surplus = {}, -- itemID -> crafted intermediates not used yet
        ranks = {},   -- see NoteRanks
    }
    local result = { entries = {}, raw = {} }
    -- Ranks are gathered before anything is counted: a recipe saved without them may share a
    -- reagent with one that has them.
    local read = {} -- recipeID -> { reagents, yield, varies }
    for _, entry in ipairs(entries) do
        local reagents, yield, varies = src.reagents(entry.recipeID)
        yield = yield or 1
        -- A yield of 1 isn't shown, so there is no minimum to explain.
        read[entry.recipeID] = { reagents = reagents, yield = yield, varies = varies and yield > 1 }
        NoteRanks(ctx.ranks, reagents or {})
    end
    for _, recipe in pairs(src.recipes) do NoteRanks(ctx.ranks, recipe.reagents or {}) end
    for _, entry in ipairs(entries) do
        local id = entry.recipeID
        local recipe = read[id]
        local reagents = recipe.reagents
        if reagents and #reagents > 0 then
            if recipe.varies then ctx.varies = true end
            if not src.settings.expandOthers then -- nothing else reads it, and the search is slow
                ctx.profession = entry.profession or ProfessionOf(id, src.recipes) or src.profession
            end
            for _, reagent in ipairs(reagents) do
                Expand(reagent.id, reagent.qty * entry.count, ctx, id, {}, 1)
            end
            result.entries[#result.entries + 1] = {
                recipeID = id,
                name = EntryName(entry, src.recipeName),
                count = entry.count,
                yield = recipe.yield,
            }
        end
    end
    if #result.entries == 0 then return nil end
    result.varies = ctx.varies
    result.ranks = ctx.ranks
    result.steps = OrderSteps(ctx)
    for _, id in ipairs(ctx.raw) do
        local need = ctx.rawNeed[id]
        local have = Owned(id, ctx)
        result.raw[#result.raw + 1] = { id = id, need = need, have = have, short = math.max(0, need - have),
            name = src.itemName(id) }
    end
    -- What you're missing first, then by name.
    table.sort(result.raw, function(a, b)
        if a.short ~= b.short then return a.short > b.short end
        return a.name < b.name
    end)
    return result
end

-- The missing materials of a breakdown as text, one "12x Copper Bar" line per item in the
-- breakdown's order; nil when nothing is short or there is no breakdown.
local function ShortageText(result)
    local lines = {}
    for _, item in ipairs(result and result.raw or {}) do
        if item.short > 0 then lines[#lines + 1] = ("%dx %s"):format(item.short, item.name) end
    end
    return #lines > 0 and table.concat(lines, "\n") or nil
end

-- Craft list ------------------------------------------------------------------------------
-- The saved list is { { recipeID, count, name, profession }, ... } with one entry per recipe.

-- A count as a whole number from 1 to MAX_COUNT.
local function ClampCount(n)
    return math.min(MAX_COUNT, math.max(1, math.floor(n)))
end

-- recipeID's entry in list and its place there, or nil when it isn't listed.
local function FindEntry(list, recipeID)
    for i, entry in ipairs(list) do
        if entry.recipeID == recipeID then return entry, i end
    end
end

-- Adds count of recipeID to list, or adds count to its entry if it's already listed.
-- name is kept only on a new entry; profession (optional) also fills in an entry without one.
-- Returns the entry.
local function AddEntry(list, recipeID, count, name, profession)
    local entry = FindEntry(list, recipeID)
    if not entry then
        entry = { recipeID = recipeID, count = 0, name = name }
        list[#list + 1] = entry
    end
    entry.profession = entry.profession or profession
    entry.count = ClampCount(entry.count + ClampCount(count))
    return entry
end

-- A clean copy of a saved list: entries need a numeric recipeID, counts become whole numbers
-- from 1 to MAX_COUNT (missing ones 1), names that aren't strings and professions that
-- aren't numbers are dropped, and repeats of a recipe merge.
local function SanitizeList(list)
    local clean = {}
    for _, entry in ipairs(list) do
        if type(entry) == "table" and type(entry.recipeID) == "number" then
            AddEntry(clean, entry.recipeID, tonumber(entry.count) or 1,
                type(entry.name) == "string" and entry.name or nil,
                type(entry.profession) == "number" and entry.profession or nil)
        end
    end
    return clean
end

EspiUtils.MaterialsCore = {
    MAX_DEPTH = MAX_DEPTH,
    MAX_COUNT = MAX_COUNT,
    ComputeList = ComputeList,
    ShortageText = ShortageText,
    EntryName = EntryName,
    ClampCount = ClampCount,
    FindEntry = FindEntry,
    AddEntry = AddEntry,
    SanitizeList = SanitizeList,
}
