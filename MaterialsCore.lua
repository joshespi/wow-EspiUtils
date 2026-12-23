-- Pure raw-materials breakdown for Materials.lua. No WoW API: everything it reads comes in
-- through the `src` table, so it can be run with plain tables.
--
-- src = {
--     recipes   = outputItemID -> { recipeID, yield, varies, profession, reagents },
--     settings  = { useIntermediates, expandOthers },
--     profession = profession the open window reports (or nil),
--     reagents  = function(recipeID) -> { { id, qty }, ... } or nil when unreadable,
--     recipeName = function(recipeID) -> string or nil,
--     owned     = function(itemID) -> count,
--     itemName  = function(itemID) -> string,
-- }

local _, EspiUtils = ...

local MAX_DEPTH = 6
local MAX_COUNT = 9999 -- the panel's count box holds 4 digits

-- top is the recipe being expanded: its own output stays raw, or it would expand into itself.
local function Lookup(id, ctx, top)
    local src = ctx.src
    local entry = src.recipes[id]
    if not entry or entry.recipeID == top then return nil end
    if not src.settings.expandOthers and entry.profession and src.profession and entry.profession ~= src.profession then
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

local function Expand(id, need, ctx, top, path, depth)
    local entry = depth <= MAX_DEPTH and not path[id] and Lookup(id, ctx, top)
    if not entry then
        AddRaw(id, need, ctx)
        return
    end
    if ctx.src.settings.useIntermediates then
        if ctx.pool[id] == nil then ctx.pool[id] = ctx.src.owned(id) end
        local take = math.min(ctx.pool[id], need)
        ctx.pool[id] = ctx.pool[id] - take
        need = need - take
        -- Intermediates used from the bags still get a row, or they vanish from the list.
        AddRaw(id, take, ctx)
    end
    if need <= 0 then return end
    local crafts = math.ceil(need / entry.yield)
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

-- Combined breakdown of a craft list (one entry for a single recipe). entries = { { recipeID, count, name }, ... } (name optional).
-- One pass shares the bag stock of intermediates and the material rows across every entry.
-- Returns { entries = { {recipeID, name, count} }, raw = { {id, need, have, short, name} },
-- steps = { {id, crafts, yield} }, varies }. Entries whose reagents can't be read are left out;
-- nil when none can be read.
local function ComputeList(src, entries)
    local ctx = {
        src = src,
        raw = {}, rawNeed = {}, steps = {}, stepOf = {}, pool = {}, varies = false,
    }
    local result = { entries = {}, raw = {} }
    for _, entry in ipairs(entries) do
        local id = entry.recipeID
        local reagents = src.reagents(id)
        if reagents and #reagents > 0 then
            for _, reagent in ipairs(reagents) do
                Expand(reagent.id, reagent.qty * entry.count, ctx, id, {}, 1)
            end
            result.entries[#result.entries + 1] = {
                recipeID = id,
                name = entry.name or src.recipeName(id) or ("recipe " .. id),
                count = entry.count,
            }
        end
    end
    if #result.entries == 0 then return nil end
    result.varies = ctx.varies
    result.steps = OrderSteps(ctx)
    for _, id in ipairs(ctx.raw) do
        local need = ctx.rawNeed[id]
        local have = src.owned(id)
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

-- Craft list ------------------------------------------------------------------------------
-- The saved list is { { recipeID, count, name }, ... } with one entry per recipe.

-- A count as a whole number from 1 to MAX_COUNT.
local function ClampCount(n)
    return math.min(MAX_COUNT, math.max(1, math.floor(n)))
end

-- Adds count of recipeID to list, or adds count to its entry if it's already listed.
-- name is kept only on a new entry. Returns the entry.
local function AddEntry(list, recipeID, count, name)
    local entry
    for _, e in ipairs(list) do
        if e.recipeID == recipeID then entry = e break end
    end
    if not entry then
        entry = { recipeID = recipeID, count = 0, name = name }
        list[#list + 1] = entry
    end
    entry.count = ClampCount(entry.count + ClampCount(count))
    return entry
end

-- A clean copy of a saved list: entries need a numeric recipeID, counts become whole numbers
-- from 1 to MAX_COUNT (missing ones 1), names that aren't strings are dropped, and repeats of a recipe merge.
local function SanitizeList(list)
    local clean = {}
    for _, entry in ipairs(list) do
        if type(entry) == "table" and type(entry.recipeID) == "number" then
            AddEntry(clean, entry.recipeID, tonumber(entry.count) or 1,
                type(entry.name) == "string" and entry.name or nil)
        end
    end
    return clean
end

EspiUtils.MaterialsCore = {
    MAX_DEPTH = MAX_DEPTH,
    MAX_COUNT = MAX_COUNT,
    ComputeList = ComputeList,
    ClampCount = ClampCount,
    AddEntry = AddEntry,
    SanitizeList = SanitizeList,
}
