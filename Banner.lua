-- Banner: the one place every alert appears, and the one place that decides whether an
-- alert may show. Alerts are queued by key and shown one at a time. Timed alerts
-- (duration set) go first-in first-out and leave on their own; persistent alerts (no
-- duration: Well Fed, rebuff) stay until dismissed and give way to timed ones.
-- Producers only push and dismiss on their own state (buff missing, interval elapsed);
-- combat, death, cinematics and the hide options are checked here, per alert.
-- Position and scale are account-wide (EspiUtilsAccountDB.banner): { x, y } is the
-- banner's center offset from the screen center in UIParent units.

local _, EspiUtils = ...

local MAX_WAIT = 60 -- seconds a timed alert may wait unstarted while blocked before it is dropped
local IDLE_ICON = "Interface\\Icons\\INV_Misc_Bell_01"
local MIN_WIDTH, MAX_WIDTH = 300, 480 -- the frame widens for long text, up to MAX_WIDTH
local TEXT_MARGIN = 64 -- what the icon and the padding take of the width
local MIN_SCALE, MAX_SCALE, SCALE_STEP = 0.5, 2, 0.1
local DEFAULT_POINT = { "TOP", "TOP", 0, -42 } -- on UIParent, until the banner is moved
local MOVE_HINT = "Drag to move. Scroll to resize."
-- Events that can change whether alerts may show. Some are not on every client: see EspiUtils.RegisterEvents.
local VISIBILITY_EVENTS = {
    "PLAYER_ENTERING_WORLD", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED",
    "PLAYER_DEAD", "PLAYER_ALIVE", "PLAYER_UNGHOST",
    "PLAYER_MOUNT_DISPLAY_CHANGED", "CINEMATIC_START", "CINEMATIC_STOP", "PLAY_MOVIE", "STOP_MOVIE",
}

local queue = {}      -- every live entry, oldest first: { key, alert, queuedAt, timer, left, startedAt }
local current         -- the entry on screen, nil when none
local layout          -- EspiUtilsAccountDB.banner, set by Banner.Init
local unlocked = false
local dragging = false -- the player is moving the banner
-- PLAYER_REGEN_DISABLED fires before InCombatLockdown() is true, so combat start is tracked here.
local combat = false
local cinematic = false -- a cinematic or movie is playing
local listeners = {}  -- Banner.OnVisibilityChanged callbacks

local Banner = {}
EspiUtils.Banner = Banner

-- Frame -------------------------------------------------------------------------

local frame = CreateFrame("Frame", nil, UIParent, "BackdropTemplate")
frame:SetSize(MIN_WIDTH, 54)
frame:SetFrameStrata("MEDIUM") -- below the world map and other full-screen panels (HIGH)
frame:SetClampedToScreen(true)
frame:SetBackdrop({
    bgFile = "Interface\\Buttons\\WHITE8X8",
    edgeFile = "Interface\\Buttons\\WHITE8X8",
    edgeSize = 1,
})
frame:SetBackdropColor(0.07, 0.065, 0.05, 0.96)
frame:SetBackdropBorderColor(0.53, 0.38, 0.19)
frame:SetMovable(true)
frame:RegisterForDrag("LeftButton")
frame:EnableMouse(false)
frame:Hide()

local icon = frame:CreateTexture(nil, "ARTWORK")
icon:SetSize(34, 34)
icon:SetPoint("LEFT", 10, 0)
icon:SetTexture(IDLE_ICON)
icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)

local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
title:SetPoint("TOPLEFT", icon, "TOPRIGHT", 10, 0)
title:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -10, -10)
title:SetJustifyH("LEFT")
title:SetWordWrap(false)

local detail = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
detail:SetPoint("BOTTOMLEFT", icon, "BOTTOMRIGHT", 10, 0)
detail:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -10, 10) -- long text stays inside the frame
detail:SetJustifyH("LEFT")
detail:SetWordWrap(false)

-- Fade in when the banner appears. Hiding stays instant.
local fade = frame:CreateAnimationGroup()
local alpha = fade:CreateAnimation("Alpha")
alpha:SetFromAlpha(0)
alpha:SetToAlpha(1)
alpha:SetDuration(0.25)
fade:SetToFinalAlpha(true)
frame:SetScript("OnShow", function() fade:Play() end)
frame:SetScript("OnHide", function(self)
    fade:Stop()
    self:StopMovingOrSizing()
end)

-- Visibility ----------------------------------------------------------------------

-- A calm moment: alive, out of combat and no cinematic. All a preview needs, since previews
-- ignore the hide options.
local function CanPreview()
    return not (combat or cinematic or InCombatLockdown() or UnitIsDeadOrGhost("player"))
end

-- Whether persistent and timed alerts may show now: alive, out of combat, no cinematic,
-- and not where the player asked to hide them. Timed alerts (posture, water, stand
-- up, custom) also wait while AFK and can be hidden in instances.
local function Visibility()
    if not CanPreview() then return false, false end
    local general = EspiUtils.General.GetSettings()
    if general.hideMounted and IsMounted and IsMounted() then return false, false end
    local inInstance, kind = IsInInstance()
    if general.hidePvP and (kind == "pvp" or kind == "arena") then return false, false end
    -- In instances the client can hide AFK status as a secret value; that counts as not AFK.
    local afk = UnitIsAFK and UnitIsAFK("player")
    if EspiUtils.IsSecret(afk) then afk = false end
    local timed = not (general.timedHideInstances and inInstance) and not afk
    return true, timed
end

-- Whether a persistent alert may show now.
function Banner.CanShow()
    return (Visibility())
end

-- Whether alert may show, given this Pick's answers for each kind. Previews ignore the
-- hide options but still wait for a calm moment.
local function Allowed(alert, normal, timed, preview)
    if alert.preview then return preview end
    if alert.timed then return timed end
    return normal
end

-- Queue ---------------------------------------------------------------------------

local function CancelTimer(entry)
    if entry.timer then
        entry.timer:Cancel()
        entry.timer = nil
    end
end

-- Stops a timed entry's countdown, keeping the time it has left.
local function PauseTimer(entry)
    if entry.timer then
        CancelTimer(entry)
        entry.left = math.max(0.1, (entry.left or entry.alert.duration) - (GetTime() - entry.startedAt))
    end
end

local Render

local function Remove(entry)
    CancelTimer(entry)
    for i, e in ipairs(queue) do
        if e == entry then
            table.remove(queue, i)
            break
        end
    end
    if current == entry then current = nil end
end

local function Expire(entry)
    entry.timer = nil
    Remove(entry)
    Render()
end

local function Find(key)
    for _, e in ipairs(queue) do
        if e.key == key then return e end
    end
end

-- Timed alerts first (the one showing, then oldest first), then the persistent one
-- already showing, then the oldest persistent. Only alerts allowed right now count.
local function Pick()
    local now = GetTime()
    for i = #queue, 1, -1 do
        local e = queue[i]
        -- Started alerts were interrupted mid-display (combat): they resume instead.
        if e.alert.duration and not e.alert.hold and not e.startedAt and e ~= current and now - e.queuedAt > MAX_WAIT then
            Remove(e)
        end
    end
    if #queue == 0 then return end
    -- Checked once per Pick, not once per entry.
    local normal, timed = Visibility()
    local preview = CanPreview()
    local best, bestRank
    for _, e in ipairs(queue) do
        if Allowed(e.alert, normal, timed, preview) then
            local rank = (e.alert.duration and 2 or 0) + (e == current and 1 or 0)
            if not best or rank > bestRank then best, bestRank = e, rank end
        end
    end
    return best
end

-- Click to fix ----------------------------------------------------------------------

-- An alert's action is run by a button from Blizzard's InsecureActionButtonTemplate that covers
-- the frame. That template isn't protected, so neither is the banner, which can still hide in combat.
-- The button only holds an action while a click is being handled (PreClick to PostClick), so what
-- it does is always checked at that moment, and nothing is left over when combat starts.
local clickButton -- nil until an action first needs it; false when this client can't make one
local pausedUntil = 0 -- when an action with a pause works again
local pressed = false -- the mouse button that started the pause hasn't come up yet

-- The action a click runs now, nil when there is none.
local function ClickAction()
    if unlocked or not current or not EspiUtils.General.GetSettings().clickFix then return end
    return current.alert.action
end

local function Paused(action)
    return action.pause and GetTime() < pausedUntil
end

-- Whether action.unit is still the player the alert is about: tokens move when the roster changes.
local function SameUnit(action)
    if not action.guid then return true end
    local guid = UnitGUID(action.unit)
    return not EspiUtils.IsSecret(guid) and guid == action.guid
end

-- Has a left click run action; nil for nothing. Other mouse buttons never have one.
local function SetClick(button, action)
    if combat or InCombatLockdown() then return end
    action = action or {}
    button:SetAttribute("type1", action.type)
    button:SetAttribute("spell1", action.spell)
    button:SetAttribute("unit1", action.unit)
    button:SetAttribute("item1", action.item)
end

local function ClickTip()
    local action = ClickAction()
    if not action then return end
    if Paused(action) then return action.pausedText end
    return "Click to " .. action.label
end

local function RefreshClickTip()
    if GameTooltip:IsOwned(clickButton) then EspiUtils.ShowTooltip(clickButton, "ANCHOR_BOTTOM", ClickTip()) end
end

-- One click runs PreClick, the action and PostClick twice, for the press and for the release.
-- The template acts on only one of them, chosen by the client's "cast on key down" setting.
local function ActsOnPress()
    local GetBool = C_CVar and C_CVar.GetCVarBool or GetCVarBool
    return GetBool and GetBool("ActionButtonUseKeyDown") and true or false
end

local function PreClick(self, _, down)
    if down then pressed = false end
    local action = ClickAction()
    -- The release of the click that started the pause may still act, in case the client didn't on the press.
    local ready = action and (pressed or not Paused(action)) and SameUnit(action)
    SetClick(self, ready and action or nil)
end

local function PostClick(self, button, down)
    down = down and true or false
    local action = ClickAction()
    -- With a modifier key held, the attributes set above don't match and nothing was used.
    if button == "LeftButton" and down == ActsOnPress() and not (IsModifierKeyDown and IsModifierKeyDown())
        and action and action.pause and not Paused(action) then
        pausedUntil = GetTime() + action.pause
        pressed = down
    end
    if not down then pressed = false end
    SetClick(self, nil)
    RefreshClickTip()
end

-- The button, or false when the client lacks the template or anything else goes wrong: alerts then
-- work without clicks. It joins the banner last, once it is known not to be protected.
local function MakeClickButton()
    local button
    local ok = pcall(function()
        button = CreateFrame("Button", nil, nil, "InsecureActionButtonTemplate")
        button:Hide()
        assert(button:GetScript("OnClick") and not button:IsProtected())
        button:RegisterForClicks("AnyUp", "AnyDown")
        button:SetScript("PreClick", PreClick)
        button:SetScript("PostClick", PostClick)
        EspiUtils.SetTooltip(button, ClickTip, "ANCHOR_BOTTOM")
        button:SetScript("OnHide", function(self)
            if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
        end)
        button:SetParent(frame)
        button:SetAllPoints(frame)
    end)
    return ok and button
end

-- Shows the button only over an alert with an action. Render calls this only out of combat.
local function UpdateClickButton()
    local action = ClickAction()
    if action and clickButton == nil then clickButton = MakeClickButton() end
    if not clickButton then return end
    clickButton:SetShown(action ~= nil)
    RefreshClickTip()
end

-- What the frame shows now, so a countdown tick only touches what changed.
local shown = {}
local function SetIfChanged(field, value, widget, method)
    if shown[field] ~= value then
        shown[field] = value
        widget[method](widget, value)
    end
end

-- Widens the frame to fit the title and text just set. Countdown ticks don't call it, so the frame
-- keeps still while one runs.
local function FitWidth()
    if not detail.GetUnboundedStringWidth then return end
    local text = math.max(title:GetUnboundedStringWidth(), detail:GetUnboundedStringWidth())
    frame:SetWidth(math.min(MAX_WIDTH, math.max(MIN_WIDTH, math.ceil(text) + TEXT_MARGIN)))
end

function Render()
    if unlocked then
        -- The alert on screen is covered by the move hint: hold its countdown until locked.
        if current then PauseTimer(current) end
        wipe(shown) -- the move hint overwrites what the cache describes
        title:SetText("Alerts")
        detail:SetText(MOVE_HINT)
        FitWidth()
        icon:SetTexture(IDLE_ICON)
        frame:EnableMouse(true)
        UpdateClickButton()
        frame:Show()
        return
    end
    local entry = Pick()
    if current and current ~= entry then PauseTimer(current) end
    if not entry then
        current = nil
        frame:Hide()
        return
    end
    local alert = entry.alert
    local appeared = entry ~= current or not frame:IsShown()
    -- The tooltip up now describes the previous alert.
    if appeared and GameTooltip:IsOwned(frame) then GameTooltip:Hide() end
    current = entry
    SetIfChanged("title", alert.title, title, "SetText")
    SetIfChanged("text", alert.text or "", detail, "SetText")
    FitWidth()
    SetIfChanged("icon", alert.icon or IDLE_ICON, icon, "SetTexture")
    SetIfChanged("mouse", alert.duration ~= nil, frame, "EnableMouse")
    UpdateClickButton()
    frame:Show()
    -- The one place the alert sound plays: whenever a different alert comes on screen.
    if appeared and EspiUtils.General.GetSettings().sound then
        EspiUtils.General.PlaySound()
    end
    if alert.duration and not entry.timer then
        -- First time on screen since it was pushed (a resume after combat isn't).
        if not entry.startedAt and alert.onShow then EspiUtils.SafeCall(alert.onShow) end
        entry.startedAt = GetTime()
        entry.timer = C_Timer.NewTimer(entry.left or alert.duration, function() Expire(entry) end)
    end
end

-- Events arrive in bursts (several frames react to the same one): render once, next frame.
local RequestRender = EspiUtils.Debounce(Render)

-- alert: { key, title, text, icon, duration, timed, hold, preview, onShow, onLeftClick, onRightClick, tooltip = { title, text }, action }
-- timed: wait while AFK and obey "hide in instances"; hold: wait for as long as it takes instead
-- of being dropped after MAX_WAIT; preview: ignore the hide options. onShow (alerts with a
-- duration): runs when the alert first comes on screen, not when it resumes after combat.
-- onLeftClick, onRightClick (alerts with a duration): run as that click dismisses the alert.
-- action (alerts without a duration): what a left click does, with "clickFix" on:
-- { type = "spell", spell, unit, guid, label } or { type = "item", item = "item:<id>", label }.
-- label finishes "Click to ..."; guid: the click does nothing once unit is someone else.
-- pause: seconds after a click before another counts, with pausedText as the tooltip meanwhile.
-- Pushing a key that is already queued or showing replaces it. The banner redraws on the
-- next frame, so a burst of pushes (countdown ticks, Banner.Test) renders once.
function Banner.Push(alert)
    local entry = Find(alert.key)
    if entry then
        -- A repeated alert starts over.
        CancelTimer(entry)
        entry.left, entry.startedAt = nil, nil
        entry.queuedAt = GetTime()
    else
        entry = { key = alert.key, queuedAt = GetTime() }
        queue[#queue + 1] = entry
    end
    entry.alert = alert
    RequestRender()
end

-- For countdown ticks: changes the text of the alert queued under key in place. Unlike
-- Push it keeps the alert's timer and place, and never replays the sound; only the detail
-- line is redrawn, and only if that alert is on screen. False when key isn't queued (Push
-- it instead). Other fields (title, icon, action) need a Push.
function Banner.Update(key, text)
    local entry = Find(key)
    if not entry then return false end
    entry.alert.text = text
    if entry == current and not unlocked and frame:IsShown() then
        SetIfChanged("text", text or "", detail, "SetText")
    end
    return true
end

-- Pushes a copy of alert as a preview: it ignores the hide options and runs neither onShow nor
-- the click functions. False, and nothing queued, when previews are blocked (combat, death, a cinematic).
function Banner.Preview(alert)
    if not CanPreview() then return false end
    local copy = {}
    for key, value in pairs(alert) do copy[key] = value end
    copy.preview, copy.onShow, copy.onLeftClick, copy.onRightClick = true, nil, nil, nil
    Banner.Push(copy)
    return true
end

-- Like Push, the banner redraws on the next frame, so a dismiss and push in one tick
-- (a reminder replacing its own alert) renders once.
function Banner.Dismiss(key)
    local entry = Find(key)
    if entry then
        Remove(entry)
        RequestRender()
    end
end

-- True from PLAYER_REGEN_DISABLED on, which fires before InCombatLockdown() is true.
function Banner.InCombat()
    return combat
end

-- fn(event, canShow) runs after every visibility event or Refresh, before the banner
-- re-renders. canShow is Banner.CanShow() at that moment.
function Banner.OnVisibilityChanged(fn)
    listeners[#listeners + 1] = fn
end

local function Notify(event)
    local canShow = Banner.CanShow()
    for _, fn in ipairs(listeners) do EspiUtils.SafeCall(fn, event, canShow) end
end

-- Re-evaluate after something that may allow or block alerts changed (a setting, ...).
function Banner.Refresh()
    Notify()
    RequestRender()
end

-- Queues three sample alerts so the order and look can be checked. False when blocked.
function Banner.Test()
    if not CanPreview() then return false end
    for i = 1, 3 do
        Banner.Preview({
            key = "test" .. i, title = "Test alert " .. i, text = ("Alert %d of 3, shown in order."):format(i),
            icon = IDLE_ICON, duration = 3,
        })
    end
    return true
end

-- Position and move mode ------------------------------------------------------------

local function ValidScale(s)
    return type(s) == "number" and s >= MIN_SCALE and s <= MAX_SCALE
end

local function Place()
    if not layout then return end
    local scale = layout.scale or 1
    frame:SetScale(scale)
    frame:ClearAllPoints()
    -- SetPoint offsets are in the frame's own (scaled) units.
    if layout.x then
        frame:SetPoint("CENTER", UIParent, "CENTER", layout.x / scale, layout.y / scale)
    else
        local d = DEFAULT_POINT
        frame:SetPoint(d[1], UIParent, d[2], d[3] / scale, d[4] / scale)
    end
end

local function SavePosition()
    local x, y = frame:GetCenter()
    if not (x and layout) then return end
    local ratio = frame:GetEffectiveScale() / UIParent:GetEffectiveScale()
    local cx, cy = UIParent:GetCenter()
    layout.x, layout.y = x * ratio - cx, y * ratio - cy
end

local function Resize(delta)
    SavePosition() -- keeps the center where it is
    local scale = math.min(MAX_SCALE, math.max(MIN_SCALE, (layout.scale or 1) + delta * SCALE_STEP))
    layout.scale = math.floor(scale * 100 + 0.5) / 100
    Place()
end

local function StopDrag()
    if not dragging then return end
    dragging = false
    frame:StopMovingOrSizing()
    SavePosition()
    Place()
end

local function SetUnlocked(on)
    unlocked = on
    frame:EnableMouseWheel(on)
    StopDrag() -- combat can lock the banner in the middle of a drag
    Render()
end

-- Toggles move mode and prints the outcome; returns whether the banner is now unlocked.
function Banner.ToggleMove()
    local Print = EspiUtils.Print
    if not unlocked and (combat or InCombatLockdown()) then
        Print("Can't move the banner in combat.")
        return false
    end
    if not unlocked and UnitIsDeadOrGhost("player") then
        Print("Can't move the banner while dead.")
        return false
    end
    SetUnlocked(not unlocked)
    if unlocked then
        Print("Drag the alert banner to move it, scroll over it to resize. Right-click it or use /espiutils move to lock.")
    else
        Print("Banner locked.")
    end
    return unlocked
end

local function Lock()
    if unlocked then SetUnlocked(false) end
end

-- Back to the default position and size; prints the outcome.
function Banner.ResetPosition()
    if layout then wipe(layout) end
    Place()
    EspiUtils.Print("Banner position and size reset.")
end

frame:SetScript("OnDragStart", function(self)
    if unlocked then
        dragging = true
        self:StartMoving()
    end
end)
frame:SetScript("OnDragStop", StopDrag)
frame:SetScript("OnMouseWheel", function(_, delta)
    if unlocked and layout then Resize(delta) end
end)
-- Either click dismisses a timed alert and runs its onLeftClick or onRightClick (e.g. snooze).
-- In move mode, right-click locks.
frame:SetScript("OnMouseUp", function(_, button)
    if unlocked then
        if button == "RightButton" then Banner.ToggleMove() end
        return
    end
    local entry = current
    if not entry or not entry.alert.duration then return end
    local onClick
    if button == "RightButton" then
        onClick = entry.alert.onRightClick
    elseif button == "LeftButton" then
        onClick = entry.alert.onLeftClick
    end
    if onClick then EspiUtils.SafeCall(onClick) end
    Remove(entry)
    Render()
end)
EspiUtils.SetTooltip(frame, function()
    local tip = not unlocked and current and current.alert.tooltip
    if tip then return tip[1], tip[2] end
end, "ANCHOR_BOTTOM")

-- Setup ---------------------------------------------------------------------------

local events = CreateFrame("Frame")
events:SetScript("OnEvent", function(_, event)
    if event == "PLAYER_REGEN_DISABLED" then
        combat = true
        Lock()
    elseif event == "PLAYER_REGEN_ENABLED" then
        combat = false
    elseif event == "PLAYER_DEAD" then
        Lock()
    elseif event == "PLAYER_ENTERING_WORLD" or event == "CINEMATIC_STOP" or event == "STOP_MOVIE" then
        cinematic = false
    elseif event == "CINEMATIC_START" or event == "PLAY_MOVIE" then
        cinematic = true
    elseif event == "PLAYER_MOUNT_DISPLAY_CHANGED" and not EspiUtils.General.GetSettings().hideMounted then
        return -- mounting only matters with "Hide while mounted"
    end
    Notify(event)
    -- Hide at once as combat starts; everything else can wait a frame.
    if event == "PLAYER_REGEN_DISABLED" then Render() else RequestRender() end
end)

-- account: EspiUtilsAccountDB. Hand-edited or corrupt values fall back to defaults.
function Banner.Init(account)
    layout = EspiUtils.SubTable(account, "banner")
    if type(layout.x) ~= "number" or type(layout.y) ~= "number" then layout.x, layout.y = nil, nil end
    if not ValidScale(layout.scale) then layout.scale = nil end
    Place()

    combat = InCombatLockdown() -- after a /reload in combat
    EspiUtils.RegisterEvents(events, VISIBILITY_EVENTS)
    -- Timed reminders wait while AFK.
    pcall(events.RegisterUnitEvent, events, "PLAYER_FLAGS_CHANGED", "player")
end
