local _, EspiUtils = ...

-- Widget builders and the row pool shared by the settings pages, the Raw Materials panel
-- and the quest tracker's Sort button. Loaded right after Core.lua: MaterialsPanel.lua makes its
-- pools at load time.

-- A standard push button. The caller anchors it; text may be set later.
function EspiUtils.NewButton(parent, width, height, text)
    local button = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    button:SetSize(width, height)
    if text then button:SetText(text) end
    return button
end

-- A text box that drops focus on Escape. The caller anchors it.
function EspiUtils.NewEditBox(parent, width, height)
    local box = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
    box:SetSize(width, height)
    box:SetAutoFocus(false)
    box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    return box
end

local Pool = {}
Pool.__index = Pool

local function SetItemShown(item, on) item:SetShown(on) end

-- A list of reused rows: WoW can't destroy a frame, so unused ones are hidden. create(i)
-- makes row i. setShown(row, on) is only needed for rows that aren't a single widget. The
-- rows made so far, hidden ones included, are pool[1], pool[2] and so on.
function EspiUtils.NewPool(create, setShown)
    -- Kept out of the array part, so # and ipairs see only the rows.
    return setmetatable({ create = create, setShown = setShown or SetItemShown }, Pool)
end

-- Row i, shown, made on first use. Ask for rows in order, from 1.
function Pool:Get(i)
    local row = self[i]
    if not row then
        row = self.create(i)
        self[i] = row
    end
    self.setShown(row, true)
    return row
end

-- Hides row n and every one after it.
function Pool:HideFrom(n)
    for i = n, #self do self.setShown(self[i], false) end
end
