-- RenderScale
-- One click between a low render scale and full: a data bar widget that
-- flips the game's Render Scale (Graphics > Resolution's slider) between 33%
-- and 100%.
--
-- The case it is for: somewhere the frame rate drops and sharpness doesn't
-- matter -- a crowded city, a big fight, alt-tabbed to wait out a queue --
-- and back again after, without three menus each way.
--
-- It is the RenderScale CVar, the one Blizzard's slider writes
-- (Blizzard_SettingsDefinitions_Shared\Graphics.lua: a proxy setting over
-- CreateCVarAccessorClosures("RenderScale"), committed with the Apply flag,
-- so a plain write takes effect at once). The low end is clamped to what the
-- client allows -- the slider's own range is GetMinRenderScale() to
-- GetMaxRenderScale() -- so on a device whose floor is above 33% it goes to
-- the floor instead.
--
-- CVAR_UPDATE keeps the widget honest when the slider is moved by hand.

local AniMods = _G.AniMods

local RenderScale = {
    title = "Render Scale",
    description = "Switch the render scale between 33% and 100%.",
    dbKey = "renderScale",
    category = "At a Click",
    -- No conditions: a game setting on both clients.
}

local Broker = AniMods.Broker

local CVAR = "RenderScale"
local LOW, FULL = 0.33, 1.0
local EPSILON = 0.005   -- the CVar comes back as a string; "0.330000" and friends

local ldbObject
local popup

local function ModuleDB()
    AniModsDB.renderScale = AniModsDB.renderScale or {}
    return AniModsDB.renderScale
end

-- The game's floor for this device, never below the 33% asked for.
local function Low()
    local floor = tonumber(_G.GetMinRenderScale()) or LOW
    return math.max(LOW, floor)
end

local function Current()
    return tonumber(_G.C_CVar.GetCVar(CVAR)) or FULL
end

local function IsLow()
    return Current() < FULL - EPSILON
end

local function Percent(v)
    return ("%d%%"):format(math.floor(v * 100 + 0.5))
end

local function Toggle()
    local target = IsLow() and FULL or Low()
    if not _G.C_CVar.SetCVar(CVAR, ("%.4f"):format(target)) then
        AniMods.Print("The game refused the render scale change.")
    end
    -- CVAR_UPDATE repaints the widget; nothing else to do here.
end

-- ---------------------------------------------------------------------------
-- Broker
-- ---------------------------------------------------------------------------

function RenderScale.Update()
    if not ldbObject then return end
    local low = IsLow()
    Broker.SetText(ldbObject, Broker.BuildText(ModuleDB, {
        { text = "Render " .. Percent(Current()), color = low and "ffa640" or "ffffff" },
    }))
end

local function ShowTooltip(tt)
    tt:AddLine("Render Scale", 1, 0.82, 0)
    tt:AddDoubleLine("Now", Percent(Current()), 0.7, 0.7, 0.7, 1, 1, 1)
    tt:AddDoubleLine("Click switches to", Percent(IsLow() and FULL or Low()),
        0.7, 0.7, 0.7, 1, 1, 1)
    tt:AddLine(" ")
    tt:AddLine("Left-click: switch", 0.6, 0.6, 0.6)
    tt:AddLine("Right-click: settings", 0.6, 0.6, 0.6)
end

local function ShowPopup(anchor)
    popup = popup or AniMods.W.Tooltip()
    popup:Clear()
    ShowTooltip(popup)
    popup:Show(anchor)
end

local function InitLDB()
    ldbObject = Broker.Register("AniModsRenderScale", {
        label = "AniMods: Render Scale",
        OnClick = function(_, button)
            if button == "LeftButton" then
                Toggle()
            elseif AniMods.OpenModuleTab then
                AniMods.OpenModuleTab("RenderScale")
            end
        end,
        OnEnter = ShowPopup,
        OnLeave = function() if popup then popup:Hide() end end,
        OnTooltipShow = ShowTooltip,
    })
end

-- ---------------------------------------------------------------------------
-- Status panel
-- ---------------------------------------------------------------------------

function RenderScale:GetInfoRows()
    local rows = {}
    rows[#rows + 1] = { section = "Render scale" }
    rows[#rows + 1] = {
        label = "Now",
        value = Percent(Current()),
        help  = "The RenderScale console variable -- Graphics > Resolution's "
             .. "Render Scale slider. Below 100% the 3D world is drawn at a "
             .. "lower resolution and scaled up; the interface stays sharp.",
    }
    rows[#rows + 1] = {
        label = "Low setting",
        value = Percent(Low()),
        help  = "33%, or the lowest this device allows if that is higher.",
    }
    rows[#rows + 1] = {
        kind = "button", label = "Switch now", button = "Switch",
        onClick = Toggle,
    }
    for _, row in ipairs(Broker.SectionRows(ModuleDB, RenderScale.Update, "AniModsRenderScale")) do
        rows[#rows + 1] = row
    end
    return rows
end

-- ---------------------------------------------------------------------------
-- Lifecycle
-- ---------------------------------------------------------------------------

function RenderScale:Enable()
    InitLDB()
    local watcher = _G.CreateFrame("Frame")
    -- Every cvar write in the game comes through here, so the first job is
    -- dropping the ones that aren't ours, without allocating (SoundSwitch's
    -- note on strcmputf8i).
    watcher:RegisterEvent("CVAR_UPDATE")
    watcher:SetScript("OnEvent", function(_, _, cvar)
        if not (cvar and _G.strcmputf8i(cvar, CVAR) == 0) then return end
        RenderScale.Update()
        if AniMods.RefreshUI then AniMods.RefreshUI() end
    end)
    AniMods.W.OnReady(RenderScale.Update)
end

function RenderScale:SetEnabled()
    return true
end

AniMods.RegisterModule("RenderScale", RenderScale)
