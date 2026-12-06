-- Frame-free helpers shared by every module. No WoW API calls, so the specs load this file as is.
local _, EspiUtils = ...

-- Fills keys missing from db. opts (optional):
--   overwrite: reset every key to its default.
--   typed: also reset values whose type differs from the default's (hand-edited saves).
--   valid: { key = fn(value) }; a key whose value fails its fn is reset to the default too.
function EspiUtils.ApplyDefaults(db, defaults, opts)
    local overwrite, typed, valid
    if opts then overwrite, typed, valid = opts.overwrite, opts.typed, opts.valid end
    for k, v in pairs(defaults) do
        if overwrite or db[k] == nil or (typed and type(db[k]) ~= type(v))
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
