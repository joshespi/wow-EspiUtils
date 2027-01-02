-- Frame-free helpers shared by every module. Nothing here calls the WoW API while loading, so the
-- specs load this file as is (Debounce needs C_Timer only when its request runs).
local _, EspiUtils = ...

-- Fills keys missing from db, and resets values whose type differs from the default's (hand-edited
-- saves). opts (optional):
--   overwrite: reset every key to its default.
--   valid: { key = fn(value) }; a key whose value fails its fn is reset to the default too.
function EspiUtils.ApplyDefaults(db, defaults, opts)
    local overwrite, valid
    if opts then overwrite, valid = opts.overwrite, opts.valid end
    for k, v in pairs(defaults) do
        if overwrite or type(db[k]) ~= type(v)
            or (valid and valid[k] and not valid[k](db[k])) then
            db[k] = v
        end
    end
end

-- store[key] as a table, replacing a missing or non-table value with an empty one.
function EspiUtils.SubTable(store, key)
    if type(store[key]) ~= "table" then store[key] = {} end
    return store[key]
end

-- Repairs a saved list in place, keeping its order: runs clean(value) on everything under a number
-- key, past holes too, and keeps what it returns (nil drops the value). Other keys are left alone.
function EspiUtils.CompactList(list, clean)
    local keys, kept = {}, {}
    for key in pairs(list) do
        if type(key) == "number" then keys[#keys + 1] = key end
    end
    table.sort(keys) -- ipairs would stop at a hole
    for _, key in ipairs(keys) do
        kept[#kept + 1] = clean(list[key])
        list[key] = nil
    end
    for i, value in ipairs(kept) do list[i] = value end
end

-- Whether a and b are equal, tables by their contents.
function EspiUtils.SameValue(a, b)
    if type(a) ~= "table" or type(b) ~= "table" then return a == b end
    for k, v in pairs(a) do
        if not EspiUtils.SameValue(v, b[k]) then return false end
    end
    for k in pairs(b) do
        if a[k] == nil then return false end
    end
    return true
end

function EspiUtils.OnOff(on)
    return on and "on" or "off"
end

-- Countdown text for a remaining time ("4:05"), and the delay until the text next changes.
function EspiUtils.FormatCountdown(remaining)
    local seconds = math.ceil(remaining)
    return ("%d:%02d"):format(math.floor(seconds / 60), seconds % 60), remaining - seconds + 1
end

function EspiUtils.IsWholeInRange(value, min, max)
    return type(value) == "number" and value >= min and value <= max and value % 1 == 0
end

-- Returns request(): the first call schedules fn after delay seconds (0: next frame); calls
-- made before it runs collapse into that one. The flag clears before fn runs, so fn may request again.
function EspiUtils.Debounce(fn, delay)
    local queued = false
    local function run()
        queued = false
        fn()
    end
    return function()
        if queued then return end
        queued = true
        C_Timer.After(delay or 0, run)
    end
end
