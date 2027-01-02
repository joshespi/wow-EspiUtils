-- Spell lists are account-wide per class; macros are per-character.

local _, EspiUtils = ...

local PREFIX = "MO "
local COND = {
    help = "[@mouseover,help,nodead][]",
    harm = "[@mouseover,harm,nodead][]",
}
local LABEL = { help = "friendly", harm = "hostile" }
local KIND = { add = "help", harm = "harm" }
local MACRO_CONSTS = Constants and Constants.MacroConsts or {}
local MAX_ACCOUNT_MACROS = MACRO_CONSTS.MAX_ACCOUNT_MACROS or 120
local MAX_CHARACTER_MACROS = MACRO_CONSTS.MAX_CHARACTER_MACROS or 18

local spells -- this class's list, set by InitMouseover

local say = EspiUtils.Printer("Mouseover", "33ccff")

-- Macro names cap at 16 bytes; back off so a multi-byte character isn't cut in half.
local function macroName(spell)
    local s, n = PREFIX .. spell, 16
    local b = s:byte(n + 1)
    while b and b >= 0x80 and b < 0xC0 do
        n = n - 1
        b = s:byte(n + 1)
    end
    return s:sub(1, n)
end

local function macroBody(spell, kind)
    return ("#showtooltip %s\n/cast %s %s"):format(spell, COND[kind], spell)
end

-- Returns the entry matching spell (case-insensitive), or, as a third value, the
-- name of another entry whose truncated macro name collides with spell's.
local function find(spell)
    local lower, name = spell:lower(), macroName(spell)
    local clash
    for i, e in ipairs(spells) do
        if e.name:lower() == lower then
            return i, e
        end
        if not clash and macroName(e.name) == name then
            clash = e.name
        end
    end
    return nil, nil, clash
end

-- Character macro index for name, 0 if none, nil if an account macro holds the name.
local function macroIndex(name)
    local idx = GetMacroIndexByName(name)
    if idx > 0 and idx <= MAX_ACCOUNT_MACROS then
        return nil
    end
    return idx
end

-- A character macro this addon made: "MO " name and the exact body macroBody writes.
-- Returns its spell, or nil: hand-made macros that happen to start with "MO " are left alone.
local function ourMacroSpell(name, body)
    if not name or name:sub(1, #PREFIX) ~= PREFIX then return nil end
    local tip, kind, cast = strtrim(body or ""):match("^#showtooltip (.-)\n/cast %[@mouseover,(%a+),nodead%]%[%] (.+)$")
    return COND[kind] and tip == cast and tip or nil
end

-- Deletes this addon's character macros for spells no longer in the list, for example
-- spells removed on another character of the same class. Returns how many were deleted.
local function prune(numChar)
    local wanted, listed = {}, {}
    for _, e in ipairs(spells) do wanted[macroName(e.name)], listed[e.name] = true, true end
    local removed = 0
    -- Highest index first: deleting a macro shifts the ones after it down.
    for idx = MAX_ACCOUNT_MACROS + numChar, MAX_ACCOUNT_MACROS + 1, -1 do
        local name, _, body = GetMacroInfo(idx)
        local spell = ourMacroSpell(name, body)
        -- A renamed copy of a listed spell's macro stays.
        if spell and not listed[spell] and not wanted[name] then
            DeleteMacro(idx)
            removed = removed + 1
        end
    end
    return removed
end

-- Creates, updates and removes the macros. Never prints. Returns { made, updated, removed,
-- notes = { text, ... } } where notes lists what was skipped.
local function apply()
    local notes = {}
    local made, updated = 0, 0
    local _, numChar = GetNumMacros()
    local removed = prune(numChar)
    numChar = numChar - removed
    for _, e in ipairs(spells) do
        local name, body = macroName(e.name), macroBody(e.name, e.kind)
        local idx = macroIndex(name)
        if not idx then
            notes[#notes + 1] = "account macro already named " .. name .. ", skipped: " .. e.name
        elseif idx == 0 then
            if numChar >= MAX_CHARACTER_MACROS then
                notes[#notes + 1] = "character macro slots full, skipped: " .. e.name
            else
                CreateMacro(name, "INV_Misc_QuestionMark", body, true)
                numChar = numChar + 1
                made = made + 1
            end
        else
            local current = GetMacroBody(idx)
            if strtrim(current or "") ~= body then
                if ourMacroSpell(name, current) then
                    EditMacro(idx, name, nil, body)
                    updated = updated + 1
                else
                    notes[#notes + 1] = "your own macro is named " .. name .. ", skipped: " .. e.name
                end
            end
        end
    end

    return { made = made, updated = updated, removed = removed, notes = notes }
end

-- The game's macro window saves its text by macro number when it closes. Creating or deleting a
-- macro shifts the numbers, so a sync in between could make it save over a different macro.
local sync
local windowHooked, waitingForWindow = false, false

-- Whether the macro window is open; if so, syncs once it closes.
local function waitForMacroWindow()
    if not (MacroFrame and MacroFrame:IsShown()) then return false end
    waitingForWindow = true
    if not windowHooked then
        windowHooked = true
        MacroFrame:HookScript("OnHide", function() -- after the window's own handler has saved
            if not waitingForWindow then return end
            waitingForWindow = false
            sync()
        end)
    end
    return true
end

-- Syncs now, or once combat ends and the macro window is closed. verbose: also report when nothing
-- needed to change (the sync command and button). Returns false and what it waits for when it
-- has to wait.
function sync(verbose)
    if InCombatLockdown() then
        EspiUtils.AfterCombat("mouseover", sync)
        return false, "in combat, macros sync when it ends"
    end
    if waitForMacroWindow() then
        return false, "the macro window is open, macros sync when you close it"
    end
    local result = apply()
    for _, note in ipairs(result.notes) do say(note) end
    if result.made + result.updated + result.removed > 0 then
        say(("macros synced: %d created, %d updated, %d removed"):format(result.made, result.updated, result.removed))
    elseif verbose then
        say("macros up to date")
    end
    return true
end

local function requestSync(verbose)
    local done, reason = sync(verbose)
    if not done then say(reason) end
end

-- Spellbook scan (castable spells only), cached until the book changes.
local book -- sorted { {name=, lower=, icon=}, ... }

local function scanBook()
    local out, seen = {}, {}
    local SB = C_SpellBook
    if not (SB and SB.GetNumSpellBookSkillLines and Enum.SpellBookSpellBank) then
        return out
    end
    local bank = Enum.SpellBookSpellBank.Player
    local spellType = Enum.SpellBookItemType and Enum.SpellBookItemType.Spell
    for line = 1, SB.GetNumSpellBookSkillLines() do
        local li = SB.GetSpellBookSkillLineInfo(line)
        if li and not li.offSpecID then
            for slot = li.itemIndexOffset + 1, li.itemIndexOffset + li.numSpellBookItems do
                local info = SB.GetSpellBookItemInfo(slot, bank)
                if info and info.itemType == spellType and not info.isPassive
                    and not info.isOffSpec and info.name and not seen[info.name] then
                    seen[info.name] = true
                    out[#out + 1] = { name = info.name, lower = info.name:lower(), icon = info.iconID }
                end
            end
        end
    end
    table.sort(out, function(a, b) return a.name < b.name end)
    return out
end

local function getBook()
    book = book or scanBook()
    return book
end

-- Edit distance. The two rows are reused between calls (only indexes 0..#b are read).
local rowA, rowB = {}, {}
local function distance(a, b)
    local prev, cur = rowA, rowB
    for j = 0, #b do prev[j] = j end
    for i = 1, #a do
        cur[0] = i
        local ai = a:byte(i)
        for j = 1, #b do
            local cost = ai == b:byte(j) and 0 or 1
            cur[j] = math.min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + cost)
        end
        prev, cur = cur, prev
    end
    return prev[#b]
end

-- Best spellbook match for typed text, or nil when none/ambiguous (second value lists ambiguous names).
local function resolveSpell(text)
    local lower = text:lower()
    local entries = getBook()
    local function unique(test)
        local hits = {}
        for _, e in ipairs(entries) do
            if test(e.lower) then hits[#hits + 1] = e.name end
        end
        if #hits == 1 then return hits[1] end
        if #hits > 1 then return nil, hits end
    end
    local hit = unique(function(n) return n == lower end)
    if hit then return hit end
    local amb
    hit, amb = unique(function(n) return n:sub(1, #lower) == lower end)
    if hit or amb then return hit, amb end
    hit, amb = unique(function(n) return n:find(lower, 1, true) ~= nil end)
    if hit or amb then return hit, amb end
    local best, bestD, tie
    local maxD = math.min(2, math.floor(#lower / 4)) -- short names get little or no fuzz
    -- At 0 only an exact match would do, and that was checked above.
    if maxD == 0 then return end
    for _, e in ipairs(entries) do
        -- The distance is at least the length difference.
        local d = math.abs(#e.lower - #lower) <= maxD and distance(lower, e.lower) or maxD + 1
        if d <= maxD then
            if not bestD or d < bestD then
                best, bestD, tie = e.name, d, false
            elseif d == bestD then
                tie = true
            end
        end
    end
    if best and not tie then return best end
end

-- Stands in for a comma inside a spell link's name while the text is split.
local LINK_COMMA = "\1"
-- Put around each link's name, so links with only spaces between them can be told apart.
local LINK_EDGE = "\2"

-- text with each spell link replaced by the spell's name, its commas as LINK_COMMA. A comma goes
-- between links that have none.
local function unlinkSpells(text)
    local count
    text, count = text:gsub("|Hspell:(%d+)[^|]*|h%[?(.-)%]?|h", function(id, shown)
        local name = C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(tonumber(id))
        return LINK_EDGE .. (name or shown):gsub(",", LINK_COMMA) .. LINK_EDGE
    end)
    if count == 0 then return text end
    -- the link's colour codes
    text = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|cn[^:]*:", ""):gsub("|r", "")
    return (text:gsub(LINK_EDGE .. "%s*" .. LINK_EDGE, ","):gsub(LINK_EDGE, ""))
end

-- Whether name is a listed spell or one in the spellbook.
local function isSpell(name)
    if find(name) then return true end
    local lower = name:lower()
    for _, e in ipairs(getBook()) do
        if e.lower == lower then return true end
    end
    return false
end

-- The comma-separated spell names in text, trimmed, blanks left out. Some names hold commas
-- ("Storm, Earth, and Fire"), so the longest run of pieces that is one spell's name stays whole.
local function splitSpells(text)
    local pieces = {}
    for piece in unlinkSpells(text):gmatch("[^,]+") do
        piece = strtrim(piece):gsub(LINK_COMMA, ",")
        if piece ~= "" then pieces[#pieces + 1] = piece end
    end
    local names, i = {}, 1
    while i <= #pieces do
        local last = #pieces
        while last > i and not isSpell(table.concat(pieces, ", ", i, last)) do last = last - 1 end
        names[#names + 1] = table.concat(pieces, ", ", i, last)
        i = last + 1
    end
    return names
end

local function add(cmd, list)
    local kind = KIND[cmd]
    local changed = false
    local names = splitSpells(list)
    for _, spell in ipairs(names) do
        -- A listed spell may be another spec's, so the spellbook doesn't get to correct it.
        local _, existing, clash = find(spell)
        if not existing then
            local fixed, ambiguous = resolveSpell(spell)
            if fixed and fixed ~= spell then
                say(("corrected '%s' -> '%s'"):format(spell, fixed))
                spell = fixed
            elseif ambiguous then
                say(spell .. ": matches " .. table.concat(ambiguous, ", ") .. " (using as typed)")
            end
            _, existing, clash = find(spell)
        end
        if clash then
            say(spell .. ": macro name same as " .. clash .. " after truncation, skipped")
        else
            if existing then
                existing.kind = kind
            else
                table.insert(spells, { name = spell, kind = kind })
            end
            if C_Spell and C_Spell.GetSpellInfo and not C_Spell.GetSpellInfo(spell) then
                say(spell .. ": not in your spellbook (other spec?), saved anyway")
            end
            changed = true
        end
    end
    if #names == 0 then
        say("usage: /espiutils mouseover " .. cmd .. " Spell One, Spell Two")
    elseif changed then
        requestSync()
    end
    return changed
end

local function setKind(spell, kind)
    local _, e = find(spell)
    if e and COND[kind] then
        e.kind = kind
        requestSync()
    end
end

-- The sync's prune deletes the removed spells' macros (only ones this addon wrote), and
-- waits for combat to end.
local function remove(list)
    local changed = false
    for _, spell in ipairs(splitSpells(list)) do
        local i = find(spell)
        if i then
            local e = table.remove(spells, i)
            say("removed " .. e.name)
            changed = true
        else
            say("not in list: " .. spell)
        end
    end
    if changed then requestSync() end
end

local function list()
    if #spells == 0 then
        say("empty. /espiutils mouseover add Spell One, Spell Two")
        return
    end
    for _, e in ipairs(spells) do
        say(("%s (%s)"):format(e.name, LABEL[e.kind]))
    end
end

local function help()
    say("/espiutils mouseover add Spell, Spell - friendly mouseover, falls back to target")
    say("/espiutils mouseover harm Spell, Spell - hostile mouseover, falls back to target")
    say("/espiutils mouseover del Spell, Spell - remove from list and delete macro")
    say("/espiutils mouseover list - show this class's list")
    say("/espiutils mouseover sync - force a sync")
    say("Shift-click spells from the spellbook to insert them.")
end

-- action is already lowercased by the /espiutils dispatcher; value is the text after it, the
-- spell names with their case kept.
function EspiUtils.HandleMouseoverCommand(action, value)
    if KIND[action] then
        add(action, value)
    elseif action == "del" or action == "remove" then
        remove(value)
    elseif action == "list" then
        list()
    elseif action == "sync" then
        requestSync(true)
    else
        help()
    end
end

-- Used by the options screen, and only valid once the module is ready
-- (EspiUtils.ready.mouseover): spells is nil while it is off. Add returns true if the
-- list changed; the other actions return nothing and report through chat.
EspiUtils.Mouseover = {
    Add = add,
    SetKind = setKind,
    Remove = remove,
    Sync = function() requestSync(true) end,
    GetList = function() return spells end,
    -- Whether spell is in the list (case-insensitive, like every list lookup).
    Has = function(spell) return find(spell) ~= nil end,
    GetSpellbook = getBook,
    LABEL = LABEL,
}

local f = CreateFrame("Frame")
f:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_LOGIN" then
        sync() -- macros can't be read or written before login
    elseif event == "SPELLS_CHANGED" or event == "PLAYER_SPECIALIZATION_CHANGED" then
        book = nil
    end
end)

-- SavedVariables can be hand-edited or corrupt. Fixes one entry of the saved list: plain text becomes
-- a friendly spell, an unknown kind becomes help, and only one without a usable name is dropped.
local function cleanEntry(e)
    if type(e) == "string" then e = { name = strtrim(e), kind = "help" } end
    if type(e) ~= "table" or type(e.name) ~= "string" or not e.name:find("%S") then return nil end
    if not COND[e.kind] then e.kind = "help" end
    return e
end

-- Whether the client has every macro function this file calls.
local function HasMacroAPI()
    return GetNumMacros and GetMacroInfo and GetMacroBody and GetMacroIndexByName
        and CreateMacro and EditMacro and DeleteMacro and true or false
end

-- settings: EspiUtilsAccountDB.mouseover, left as it is on a client without the macro functions.
function EspiUtils.InitMouseover(settings)
    if not HasMacroAPI() then return "unsupported" end
    spells = EspiUtils.SubTable(EspiUtils.SubTable(settings, "spells"), EspiUtils.PlayerClass)
    EspiUtils.CompactList(spells, cleanEntry)
    f:RegisterEvent("PLAYER_LOGIN")
    f:RegisterEvent("SPELLS_CHANGED")
    f:RegisterEvent("PLAYER_SPECIALIZATION_CHANGED")
end
