local _, EspiUtils = ...

-- The Mouseover Macros settings page: the spell list and the "Pick spells" window.

local Kit = EspiUtils.OptionsKit
local PAGE_WIDTH = Kit.PAGE_WIDTH
local PlaceEditBox = Kit.PlaceEditBox
local AddNote = Kit.AddNote
local AddHeader = Kit.AddHeader
local AddButtons = Kit.AddButtons
local Tooltip = Kit.Tooltip
local NewButton = EspiUtils.NewButton

-- The "Pick spells" window: the spellbook with a search box. mo.Add takes the
-- picked spell, then onAdded runs. Call picker.refresh() whenever it is shown.
local function CreateSpellPicker(mo, onAdded)
    local picker = EspiUtils.NewWindow("EspiUtilsSpellPicker", "Pick spells", 380, 440)

    local search = PlaceEditBox(picker, 330, 18, -34)

    local scroll = CreateFrame("ScrollFrame", nil, picker, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 12, -62)
    scroll:SetPoint("BOTTOMRIGHT", -32, 10)
    local content = CreateFrame("Frame", nil, scroll)
    content:SetSize(320, 1)
    scroll:SetScrollChild(content)

    local ROW = 26
    local none = content:CreateFontString(nil, "ARTWORK", "GameFontDisable")
    none:SetPoint("TOPLEFT", 4, -6)
    none:SetWidth(310)
    none:SetJustifyH("LEFT")
    local pickRows = EspiUtils.NewPool(function(i)
        local row = CreateFrame("Frame", nil, content)
        row:SetSize(320, ROW)
        row:SetPoint("TOPLEFT", 0, -(i - 1) * ROW)
        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetSize(20, 20)
        row.icon:SetPoint("LEFT", 2, 0)
        row.hostile = NewButton(row, 56, 22, "Hostile")
        row.hostile:SetPoint("RIGHT", -2, 0)
        row.friendly = NewButton(row, 56, 22, "Friendly")
        row.friendly:SetPoint("RIGHT", row.hostile, "LEFT", -2, 0)
        row.label = row:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
        row.label:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
        row.label:SetPoint("RIGHT", row.friendly, "LEFT", -4, 0)
        row.label:SetJustifyH("LEFT")
        local function pick(cmd)
            return function()
                if mo.Add(cmd, row.spell) then
                    onAdded()
                    picker.refresh()
                end
            end
        end
        row.friendly:SetScript("OnClick", pick("add"))
        row.hostile:SetScript("OnClick", pick("harm"))
        return row
    end)

    picker.refresh = function()
        local q = strtrim(search:GetText()):lower()
        local n = 0
        for _, e in ipairs(mo.GetSpellbook()) do
            if q == "" or e.lower:find(q, 1, true) then
                n = n + 1
                local row = pickRows:Get(n)
                row.spell = e.name
                row.icon:SetTexture(e.icon)
                row.label:SetText(e.name)
                local shade = mo.Has(e.name) and 0.5 or 1 -- dim spells already in the list
                row.label:SetTextColor(shade, shade, shade)
            end
        end
        pickRows:HideFrom(n + 1)
        none:SetShown(n == 0)
        none:SetText(q == "" and "No castable spells found. The spellbook can't be read on this client." or "No spells match.")
        content:SetHeight(math.max(1, n * ROW))
    end
    search:SetScript("OnTextChanged", function() picker.refresh() end)
    return picker
end

-- Shift-clicking a spell in the spellbook hands its link to the chat box. Puts the spell's name in
-- box too while that has the focus, after a comma when there is text already.
local function AcceptSpellLinks(box)
    local function insert(link)
        if type(link) ~= "string" or not box:HasFocus() then return end
        local name = link:match("|Hspell:[^|]*|h%[?(.-)%]?|h")
        if not name then return end
        local text = strtrim(box:GetText()):gsub("%s*,$", "")
        box:SetText(text == "" and name or text .. ", " .. name)
    end
    -- Newer clients moved the function; the old name is then only an alias.
    if ChatFrameUtil and ChatFrameUtil.InsertLink then
        hooksecurefunc(ChatFrameUtil, "InsertLink", insert)
    elseif ChatEdit_InsertLink then
        hooksecurefunc("ChatEdit_InsertLink", insert)
    end
end

function EspiUtils.BuildMouseoverPage(panel)
    AddNote(panel, "Keeps a mouseover cast macro (named \"MO <spell>\") for each spell in this class's list. The list is shared by your characters of the same class; macros are per character. Changes made in combat apply when it ends, and those made while the game's macro window is open apply when you close it.")
    local mo = EspiUtils.Mouseover

    local box = PlaceEditBox(panel, 360, 22, panel.y)
    box:SetMaxLetters(200)
    AcceptSpellLinks(box)
    panel.y = panel.y - 30

    local refreshList
    local function act(cmd)
        return function()
            local text = strtrim(box:GetText())
            if text ~= "" then
                if mo.Add(cmd, text) then
                    box:SetText("")
                    box:ClearFocus()
                    refreshList()
                end
            end
        end
    end
    local picker
    local function openPicker()
        if picker then
            picker:SetShown(not picker:IsShown())
        else
            picker = CreateSpellPicker(mo, refreshList) -- a new frame starts shown
        end
        if picker:IsShown() then picker.refresh() end
    end
    -- The picker belongs to this page: close it along with the Settings window.
    panel:HookScript("OnHide", function() if picker then picker:Hide() end end)

    local addFriendly = act("add")
    box:SetScript("OnEnterPressed", addFriendly)

    AddNote(panel, "Type spell names (comma separated) or shift-click them in the spellbook, then press Enter (adds as friendly) or pick a button.")
    AddButtons(panel, {
        { label = "Add friendly", width = 110, tip = "Mouseover friendly, falls back to your target.",
          onClick = addFriendly },
        { label = "Add hostile", width = 110, tip = "Mouseover hostile, falls back to your target.",
          onClick = act("harm") },
        { label = "Pick spells", width = 90, tip = "Choose from your spellbook.", onClick = openPicker },
        { label = "Sync now", width = 90, onClick = mo.Sync },
    })

    AddHeader(panel, "Spells for this class")
    local listTop = panel.y
    local emptyText = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    emptyText:SetPoint("TOPLEFT", 16, listTop)
    emptyText:SetText("No spells yet. Add one above.")

    local ROW_HEIGHT = 24
    local rows = EspiUtils.NewPool(function(i)
        local row = CreateFrame("Frame", nil, panel)
        row:SetSize(PAGE_WIDTH, ROW_HEIGHT)
        row:SetPoint("TOPLEFT", 16, listTop - (i - 1) * ROW_HEIGHT)

        row.remove = NewButton(row, 24, 22, "X")
        row.remove:SetPoint("LEFT", 0, 0)
        row.remove:SetScript("OnClick", function()
            mo.Remove(row.entry.name)
            refreshList()
        end)
        Tooltip(row.remove, "Remove this spell and delete its macro.")

        row.kind = NewButton(row, 80, 22)
        row.kind:SetPoint("LEFT", row.remove, "RIGHT", 4, 0)
        row.kind:SetScript("OnClick", function()
            mo.SetKind(row.entry.name, row.entry.kind == "help" and "harm" or "help")
            refreshList()
        end)
        Tooltip(row.kind, "Click to switch between friendly and hostile.")

        row.label = row:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
        row.label:SetPoint("LEFT", row.kind, "RIGHT", 8, 0)
        return row
    end)

    refreshList = function()
        local spells = mo.GetList()
        emptyText:SetShown(#spells == 0)
        for i, e in ipairs(spells) do
            local row = rows:Get(i)
            row.entry = e
            row.label:SetText(e.name)
            local kind = (mo.LABEL[e.kind] or "?"):gsub("^%l", string.upper) -- "Friendly", like the picker
            row.kind:SetText(kind)
        end
        rows:HideFrom(#spells + 1)
        panel.bottom = listTop - math.max(1, #spells) * ROW_HEIGHT
        panel.FitHeight()
    end
    panel.refreshers[#panel.refreshers + 1] = refreshList
end
