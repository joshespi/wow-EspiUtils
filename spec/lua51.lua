-- Loaded by .busted before the specs. Stock Lua 5.1 drops extra arguments to xpcall, but the
-- game's Lua 5.1 passes them on, and EspiUtils.SafeCall relies on that. Does nothing on Lua 5.4.
local ok, n = xpcall(function(...) return select("#", ...) end, print, 1)
if ok and n == 0 then
    local raw = xpcall
    function _G.xpcall(fn, handler, ...)
        local args, count = { ... }, select("#", ...)
        return raw(function() return fn(unpack(args, 1, count)) end, handler)
    end
end
