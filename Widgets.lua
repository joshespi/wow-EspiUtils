local _, EspiUtils = ...

-- Widget builders and the row pool shared by the settings pages, the Raw Materials panel and
-- its copy window, and the quest tracker's Sort button. Loaded right after Core.lua:
-- MaterialsPanel.lua makes its pools at load time.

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

-- A movable window with a title bar in the middle of the screen, closed by Escape while no box in
-- it has the focus. name is the frame's global name.
function EspiUtils.NewWindow(name, title, width, height)
    local frame = CreateFrame("Frame", name, UIParent, "BasicFrameTemplateWithInset")
    frame:SetSize(width, height)
    frame:SetPoint("CENTER")
    frame:SetFrameStrata("DIALOG")
    frame:SetMovable(true)
    frame:EnableMouse(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
    frame.TitleText:SetText(title)
    table.insert(UISpecialFrames, name)
    return frame
end

-- A small window holding text to copy elsewhere: a multi-line box, selected when opened, that
-- Escape closes. Addons can't write the clipboard, so the player presses Ctrl+C. name is the
-- frame's global name. Returns { frame, Open(text), Update(text), IsShown() }; a nil text
-- leaves the box empty and shows emptyText.
function EspiUtils.NewCopyWindow(name, title, emptyText)
    local frame = EspiUtils.NewWindow(name, title, 360, 300)

    local hint = frame:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    hint:SetPoint("TOPLEFT", 12, -32)

    local scroll = CreateFrame("ScrollFrame", nil, frame, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 12, -50)
    scroll:SetPoint("BOTTOMRIGHT", -32, 10)
    local box = CreateFrame("EditBox", nil, scroll)
    box:SetMultiLine(true)
    box:SetAutoFocus(false)
    box:SetFontObject("ChatFontNormal")
    box:SetWidth(310)
    box:SetScript("OnEscapePressed", function(self)
        self:ClearFocus()
        frame:Hide()
    end)
    scroll:SetScrollChild(box)
    frame:SetScript("OnHide", function() box:ClearFocus() end)

    local current -- the text last put in the box

    local function SetText(text)
        current = text
        hint:SetText(text and "Ctrl+C to copy" or emptyText)
        box:SetText(text or "")
        box:SetCursorPosition(0)
        box:HighlightText()
    end

    return {
        frame = frame,
        Open = function(text)
            frame:Show()
            SetText(text)
            box:SetFocus()
        end,
        -- Unchanged text is left alone, so a selection the player made stays.
        Update = function(text)
            if text ~= current then SetText(text) end
        end,
        IsShown = function() return frame:IsShown() end,
    }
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
