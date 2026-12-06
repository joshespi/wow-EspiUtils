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

local function Lookup(id, ctx)
    local src = ctx.src
    local entry = src.recipes[id]
    if not entry or entry.recipeID == ctx.topRecipe then return nil end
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

local function Expand(id, need, ctx, path, depth)
    local entry = depth <= MAX_DEPTH and not path[id] and Lookup(id, ctx)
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
    path[id] = true
    for _, reagent in ipairs(entry.reagents) do
        Expand(reagent.id, reagent.qty * crafts, ctx, path, depth + 1)
    end
    path[id] = nil
    if entry.varies then ctx.varies = true end
    local step = ctx.stepOf[id]
    if not step then
        step = { id = id, crafts = 0, yield = entry.yield }
        ctx.stepOf[id] = step
        ctx.steps[#ctx.steps + 1] = step
    end
    step.crafts = step.crafts + crafts
end

-- Breakdown of `count` crafts of recipeID: { name, count, raw = { {id, need, have, short, name} },
-- steps = { {id, crafts, yield} }, varies }. nil when the recipe can't be read.
local function Compute(src, recipeID, count)
    local reagents = src.reagents(recipeID)
    if not reagents or #reagents == 0 then return nil end
    local ctx = {
        src = src, topRecipe = recipeID,
        raw = {}, rawNeed = {}, steps = {}, stepOf = {}, pool = {}, varies = false,
    }
    for _, reagent in ipairs(reagents) do
        Expand(reagent.id, reagent.qty * count, ctx, {}, 1)
    end
    local result = { count = count, raw = {}, steps = ctx.steps, varies = ctx.varies }
    result.name = src.recipeName(recipeID) or ("recipe " .. recipeID)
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

EspiUtils.MaterialsCore = {
    MAX_DEPTH = MAX_DEPTH,
    Compute = Compute,
}
