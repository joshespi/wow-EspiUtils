-- The craft list line in item tooltips: "Craft list: need 12, have 5" on every material of the
-- list, whichever quality rank it is. Materials.lua says when the numbers may have changed; until
-- then they are remembered, since tooltips are drawn all the time, in combat too.

local _, EspiUtils = ...

local RETRY_DELAY = 5 -- seconds before recipes that couldn't be read are tried again
local R, G, B = 0.4, 0.8, 1 -- the Materials chat label's color

local source     -- what Materials.lua passed to Attach; nil until then
local rowOf      -- itemID -> its material row; nil until the next tooltip needs it

local function Forget()
    rowOf = nil
end

local ForgetLater = EspiUtils.Debounce(Forget, RETRY_DELAY)

-- Rows by the item IDs of every rank. An item with a row of its own keeps that one, even when it
-- is also another row's rank; between two rows it is only a rank of, the one missing more wins
-- (rows come in that order).
local function MapRows(result)
    local map = {}
    for _, row in ipairs(result.raw) do map[row.id] = row end
    for _, row in ipairs(result.raw) do
        for other in pairs(result.ranks[row.id] or {}) do map[other] = map[other] or row end
    end
    return map
end

local function RowFor(itemID)
    if not rowOf then
        local ok, result, complete = EspiUtils.SafeCall(source.Breakdown)
        -- After an error there is no line until something changes, or every tooltip would raise it.
        rowOf = ok and result and MapRows(result) or {}
        if ok and not complete then ForgetLater() end
    end
    return rowOf[itemID]
end

local function OnTooltip(tooltip, data)
    if not source.IsOn() then return end
    if not tooltip or EspiUtils.IsSecret(data) or not data then return end
    if tooltip.IsForbidden and tooltip:IsForbidden() then return end
    local itemID = data.id
    if EspiUtils.IsSecret(itemID) or not itemID then return end
    local row = RowFor(itemID)
    if not row then return end
    local have = row.short > 0 and tostring(row.have) or "all"
    tooltip:AddLine(("Craft list: need %d, have %s"):format(row.need, have), R, G, B)
end

-- Starts adding the line, on clients with the tooltip API. from: { IsOn, Breakdown }, see
-- Materials.lua. Called once: a tooltip hook can't be removed.
local function Attach(from)
    local item = Enum and Enum.TooltipDataType and Enum.TooltipDataType.Item
    if not (item and TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall) then return end
    source = from
    TooltipDataProcessor.AddTooltipPostCall(item, OnTooltip)
end

EspiUtils.MaterialsTooltip = { Attach = Attach, Forget = Forget }
