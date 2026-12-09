-- Warn -- post a line into whatever on-screen warning display you already have.
--
-- NOT A DISPLAY OF OUR OWN. You have already placed, sized and coloured a
-- warning area; a second one from us would be another thing to move and
-- another style to keep in line with the rest. We post into yours, and when
-- there is none we stay quiet -- an unpositioned warning nobody asked for is
-- worse than no warning.
--
-- This started inside Gear Sync and moved here when a second module wanted
-- the same thing. Nothing about the plumbing was ever specific to gear: the
-- part that differs between callers is the sentence and the key it is filed
-- under, and both are arguments.
--
-- ── EllesmereUI: its alert stack, not its alerts ─────────────────────────────
--
-- EllesmereUIQoL_Alerts.lua gives Combat Alert, Potion Ready and Unspent
-- Talents (and Unspent Legacy on Forever) ONE movable anchor -- Unlock Mode's
-- "Alerts" -- and stacks each alert's line under it. Its lines still take no
-- message from outside: Alerts.Line(id) only builds ids from its own local
-- DEFS list, and borrowing one of those would put our sentence where your
-- talent reminder belongs.
--
-- What CAN be shared is the place and the look, and those are the part that
-- matters -- "you already placed and styled a warning area" is exactly what
-- the Alerts anchor is. So our lines are our own frames, drawn the way
-- EllesmereUI draws its own (ApplyModuleFont at the "extras" font, outlined,
-- its default 22px, HIGH strata, no mouse) and stacked directly UNDER
-- whichever of its lines are up. Moving the Alerts anchor in Unlock Mode moves
-- ours with it. Its anchor frame is reached through the unlock element it
-- registers (getFrame), which hands it back only while one of its alerts is
-- switched on; with none on, the same spot is worked out from the same saved
-- position it would use.
--
-- It is a held display, like NSRT's: a line stays while its condition is true.
--
-- Order: NSRT, EllesmereUI, BigWigs. NSRT first because that is where these
-- lines lived before and an NSRT user placed that display for exactly this;
-- EllesmereUI before BigWigs because a held line fits a standing condition
-- and BigWigs' stream does not.
--
-- ── NSRT and BigWigs ─────────────────────────────────────────────────────────
--
-- They are different KINDS of channel and are used as each was built:
--
--   NSRT's QoL text display is a list of conditions that are true right now --
--   Gateway Useable, Reset Boss. A line goes up and stays up until the thing
--   stops being true. That is the shape of every warning posted through here,
--   and it is the better of the two for it.
--
--   BigWigs' message area is a stream of things that just happened. Ours is
--   posted once when the condition appears and expires on BigWigs' own
--   schedule, because re-posting a standing fact every few seconds is how a
--   warning becomes noise.

local AniMods = _G.AniMods

local Warn = {}
AniMods.Warn = Warn

local WARN_COLOR = { 1, 0.65, 0.25 }  -- W.BADGE_WARN, the amber the panel uses

-- The icon crop every WoW icon uses -- 4..60 of a 64px canvas trims the border
-- the art is drawn with. NSRT writes its own entries exactly this way.
local function IconEscape(icon, size)
    if not icon then return "" end
    return ("|T%s:%d:%d:0:0:64:64:4:60:4:60|t "):format(icon, size, size)
end

-- Reached by shape rather than by name, the way every other foreign-addon read
-- in AniMods is: the pieces we actually call have to be there, and a partial or
-- renamed install then reads as absent instead of erroring.
local function NSRTDisplay()
    local NSI = _G.NorthernSkyRaidTools
    if type(NSI) ~= "table" or type(NSI.UpdateQoLTextDisplay) ~= "function" then return nil end
    -- Its renderer reads NSRT.QoL.TextDisplay for anchor, font and offsets, so
    -- without that table there is nothing to draw into.
    local db = _G.NSRT
    if type(db) ~= "table" or type(db.QoL) ~= "table" or type(db.QoL.TextDisplay) ~= "table" then
        return nil
    end
    return NSI, db
end

local function BigWigsMessages()
    local bw = _G.BigWigs
    if type(bw) ~= "table" or type(bw.GetPlugin) ~= "function" then return nil end
    -- The silent form: a missing plugin returns nil rather than erroring.
    local ok, plugin = _G.pcall(bw.GetPlugin, bw, "Messages", true)
    if not ok or type(plugin) ~= "table" or type(plugin.SendMessage) ~= "function" then
        return nil
    end
    return plugin
end

-- ── EllesmereUI alert stack ──────────────────────────────────────────────────

-- EllesmereUIQoL_Alerts.lua's constants, which it keeps local: its default
-- text size, the gap between stacked lines, and where the anchor sits before
-- it has ever been moved.
local EUI_SIZE = 22
local EUI_GAP = 4
local EUI_DEFAULT_POS = { point = "CENTER", relPoint = "CENTER", x = 0, y = 169 }
-- Its line ids, every client's. Order doesn't matter here: ours go under all
-- of them, so only which are up and how tall they are counts.
local EUI_LINE_IDS = { "talent", "legacy", "combat", "potion" }

local function EUIAlerts()
    local EUI = _G.EllesmereUI
    if type(EUI) ~= "table" then return nil end
    local alerts = EUI.Alerts
    if type(alerts) ~= "table" or type(alerts.Line) ~= "function" then return nil end
    if type(EUI.ApplyModuleFont) ~= "function" or type(EUI.QoLExtrasGet) ~= "function" then
        return nil
    end
    return EUI, alerts
end

local euiLines = {}       -- key -> { frame, text }, in the order first shown
local euiOrder = {}
local euiOwnAnchor        -- used only while no EllesmereUI alert is switched on
local euiHooked = {}      -- EllesmereUI line frames we follow
local euiUnlockHeld = false

-- Its anchor, through the unlock element it registers. getFrame hands it back
-- only while at least one of its alerts is on (nothing of its is built
-- otherwise), and then ours stands in at the same spot.
local function EUIAnchor(EUI)
    local reg = EUI._unlockRegisteredElements
    local elem = type(reg) == "table" and reg.EUI_CombatAlert
    if type(elem) == "table" and type(elem.getFrame) == "function" then
        local ok, frame = _G.pcall(elem.getFrame)
        if ok and frame then return frame end
    end
    if not euiOwnAnchor then
        euiOwnAnchor = _G.CreateFrame("Frame", nil, _G.UIParent)
        euiOwnAnchor:EnableMouse(false)
    end
    -- AnchorPos, as it reads it: the moved anchor, then the old Combat Alert
    -- spot, then the default.
    local pos = EUI.QoLExtrasGet("alertsPos")
    if type(pos) ~= "table" or not pos.point then pos = EUI.QoLExtrasGet("combatAlertPos") end
    if type(pos) ~= "table" or not pos.point then pos = EUI_DEFAULT_POS end
    euiOwnAnchor:SetSize(EUI_SIZE * 7, EUI_SIZE + 14)
    euiOwnAnchor:ClearAllPoints()
    euiOwnAnchor:SetPoint(pos.point, _G.UIParent, pos.relPoint or pos.point, pos.x or 0, pos.y or 0)
    return euiOwnAnchor
end

local EUILayout

local function FollowEUILine(frame)
    if euiHooked[frame] then return end
    euiHooked[frame] = true
    frame:HookScript("OnShow", function() EUILayout() end)
    frame:HookScript("OnHide", function() EUILayout() end)
end

EUILayout = function()
    local EUI, alerts = EUIAlerts()
    if not (EUI and alerts) then return end
    local anchor = EUIAnchor(EUI)
    local offset = 0
    for _, id in ipairs(EUI_LINE_IDS) do
        local line = alerts.Line(id)
        if line and line.frame then
            FollowEUILine(line.frame)
            if line.frame:IsShown() then offset = offset + line.frame:GetHeight() + EUI_GAP end
        end
    end
    for _, key in ipairs(euiOrder) do
        local line = euiLines[key]
        if line and line.frame:IsShown() then
            line.frame:ClearAllPoints()
            line.frame:SetPoint("TOP", anchor, "TOP", 0, -offset)
            offset = offset + line.frame:GetHeight() + EUI_GAP
        end
    end
end

local function EUILine(EUI, key)
    local line = euiLines[key]
    if line then return line end
    local f = _G.CreateFrame("Frame", nil, _G.UIParent)
    f:SetFrameStrata("HIGH")
    f:SetFrameLevel(60)
    f:EnableMouse(false)
    f:Hide()
    local fs = f:CreateFontString(nil, "OVERLAY")
    fs:SetPoint("CENTER")
    line = { frame = f, text = fs }
    euiLines[key] = line
    euiOrder[#euiOrder + 1] = key

    -- Unlock Mode hides its own lines while the anchor is being moved; ours
    -- step aside the same way and come back where it was dropped.
    if not euiUnlockHeld and type(EUI.RegisterUnlockModeListener) == "function" then
        euiUnlockHeld = true
        EUI:RegisterUnlockModeListener("AniMods_Warn", function(active)
            for _, l in pairs(euiLines) do
                if l.text:GetText() and l.text:GetText() ~= "" then
                    l.frame:SetShown(not active)
                end
            end
            if not active then EUILayout() end
        end)
    end
    return line
end

-- The font has to be on the FontString before any SetText: a bare one has
-- none, and SetText on it is an error ("Font not set"). Applied on every Show
-- as well as at creation, so a font change in EllesmereUI reaches the line.
local function EUIFont(EUI, line)
    local outline = (EUI.GetFontOutlineFlag and EUI.GetFontOutlineFlag("extras")) or ""
    if not outline:find("OUTLINE") then
        outline = (outline == "") and "OUTLINE" or (outline .. ", OUTLINE")
    end
    EUI.ApplyModuleFont(line.text, nil, EUI_SIZE, "extras", outline)
end

-- After SetText: the width follows the string.
local function EUISize(line)
    line.frame:SetSize(math.max(EUI_SIZE * 7, line.text:GetStringWidth() + 20), EUI_SIZE + 14)
end

-- `key` is the caller's, and is what keeps two modules' warnings apart: it is
-- written into another addon's saved variables, so it says whose it is on
-- sight and one module clearing its line cannot take down another's.
local BACKENDS = {
    {
        title  = "Northern Sky Raid Tools",
        detail = "Its QoL text display -- the one that says Gateway Useable or "
              .. "Reset Boss. The line stays up while the thing is true.",
        Available = function() return NSRTDisplay() ~= nil end,
        Show = function(key, text, icon)
            local NSI, db = NSRTDisplay()
            if not (NSI and db) then return false end
            -- Its renderer draws an entry only while NSRT.QoL[SettingsName] is
            -- truthy -- that is how its own displays are switched on and off in
            -- its options. Ours has no row there, so we set the flag ourselves.
            -- One boolean under a name that says who put it there; with AniMods
            -- gone it is read by nothing, since the entry it gated is gone too.
            db.QoL[key] = true
            NSI.QoLTextDisplays = NSI.QoLTextDisplays or {}
            NSI.QoLTextDisplays[key] = {
                SettingsName = key,
                text = IconEscape(icon, 12) .. text,
            }
            NSI:UpdateQoLTextDisplay()
            return true
        end,
        Clear = function(key)
            local NSI = NSRTDisplay()
            if not NSI or type(NSI.QoLTextDisplays) ~= "table" then return end
            if NSI.QoLTextDisplays[key] == nil then return end
            NSI.QoLTextDisplays[key] = nil
            NSI:UpdateQoLTextDisplay()
        end,
    },
    {
        title  = "EllesmereUI",
        detail = "Its Alerts stack -- where Combat Alert and Unspent Talents "
              .. "appear, moved with Unlock Mode's Alerts anchor. Drawn in its "
              .. "font and stacked under its own lines; the line stays up "
              .. "while the thing is true.",
        Available = function() return EUIAlerts() ~= nil end,
        Show = function(key, text, icon)
            local EUI = EUIAlerts()
            if not EUI then return false end
            local line = EUILine(EUI, key)
            EUIFont(EUI, line)
            line.text:SetText(IconEscape(icon, EUI_SIZE) .. text)
            line.text:SetTextColor(WARN_COLOR[1], WARN_COLOR[2], WARN_COLOR[3])
            EUISize(line)
            line.frame:SetShown(not EUI._unlockActive)
            EUILayout()
            return true
        end,
        Clear = function(key)
            local line = euiLines[key]
            if not line then return end
            line.text:SetText("")
            line.frame:Hide()
            EUILayout()
        end,
    },
    {
        title  = "BigWigs",
        detail = "Its message area, where boss warnings appear. Posted once "
              .. "when the thing becomes true rather than held there.",
        Available = function() return BigWigsMessages() ~= nil end,
        Show = function(_, text, icon)
            local plugin = BigWigsMessages()
            if not plugin then return false end
            -- BigWigs' own idiom, the one its Victory and Wipe plugins use.
            -- The colour is passed as a TABLE rather than a name, which is what
            -- makes the module and key arguments irrelevant: with a table it
            -- never consults the Colors plugin, so there is no boss module to
            -- pretend to be. Not emphasized -- that is the huge centre-screen
            -- treatment, and these are housekeeping notes, not mechanics.
            plugin:SendMessage("BigWigs_Message", plugin, nil, text, WARN_COLOR, icon, false)
            return true
        end,
        -- No Clear. A BigWigs message is something that already happened and
        -- fades on its own; there is nothing standing there to take away.
    },
}

--- The display a warning would go to right now, or nil when there is none.
--- Exported because the panel names it, and a module should not have to keep
--- its own copy of the order to say which one won.
function Warn.Pick()
    for _, backend in ipairs(BACKENDS) do
        if backend.Available() then return backend end
    end
    return nil
end

--- One module's line. Holding the backend and the text it last posted is what
--- makes Show idempotent, which both kinds of channel need for opposite
--- reasons: a held display should be left alone while nothing changes, and a
--- stream should get one message rather than one per refresh.
function Warn.New(key)
    local channel = { key = key }

    function channel:Clear()
        if not self.backend then return end
        if self.backend.Clear then self.backend.Clear(self.key) end
        self.backend, self.text = nil, nil
    end

    --- Posts `text`, or clears if there is nothing to say. Returns the backend
    --- that took it, so a caller can report where it went.
    function channel:Show(text, icon)
        if not text then
            self:Clear()
            return nil
        end

        local backend = Warn.Pick()
        if not backend then
            self:Clear()
            return nil
        end

        -- Post only when the line we would put up differs from the one already
        -- up, and take the old one down first if the display itself changed --
        -- otherwise a line is left standing in a display nobody is reading.
        if backend == self.backend and text == self.text then return backend end
        if self.backend and self.backend ~= backend then self:Clear() end

        if backend.Show(self.key, text, icon) then
            self.backend, self.text = backend, text
        end
        return self.backend
    end

    return channel
end

--- The panel rows every module with a warning shows: the switch, and which
--- display it would go to. Kept here so two modules cannot drift into
--- describing the same channel two different ways.
---
--- `getDB` is the module's own settings accessor, so the switch lives in that
--- module's saved variables rather than in a shared one.
function Warn.SectionRows(getDB, onChange, help)
    local backend = Warn.Pick()
    return {
        { section = "On-screen warning" },
        {
            label = "Warn on screen",
            get   = function() return getDB().warn ~= false end,
            set   = function(v)
                getDB().warn = v and true or false
                if onChange then onChange() end
            end,
            help  = help,
        },
        {
            label = "Channel",
            value = backend and backend.title or "none detected",
            help  = (backend and (backend.detail .. "\n\n") or "")
                 .. "Northern Sky Raid Tools first, then EllesmereUI's Alerts "
                 .. "stack, then BigWigs -- whichever is there. Nothing is drawn "
                 .. "when none is: you have already placed and styled a warning "
                 .. "area, and a second one from us would be another thing to "
                 .. "position.",
        },
    }
end
