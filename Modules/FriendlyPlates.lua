-- FriendlyPlates
-- Two quick switches on a data bar: friendly NPC nameplates on/off, and the
-- friendly nameplate style -- Name Only or Nameplate (a health bar).
--
-- The case it is for: a bodyguard or escort quest, where the NPC you are
-- keeping alive has no health bar anywhere unless friendly NPC plates are on
-- AND drawn as plates rather than names. Both live three clicks deep in
-- EllesmereUI's options, and both are wanted for ten minutes and then off.
--
-- ── Through EllesmereUINameplates, not the CVars ─────────────────────────────
--
-- EllesmereUINameplates owns these. Its profile holds showFriendlyNPCs and
-- friendlyNameOnly, and every zone change re-derives nameplateShowFriendlyNpcs
-- and the name-only CVar from them -- so a CVar written behind its back is
-- undone at the next loading screen, and inside an instance it forces NPC
-- plates off whatever the setting says (its frames can't reach protected
-- plates there). So this writes its PROFILE and then runs the same pass its
-- own option rows run, which is what keeps the two in step.
--
-- The setters below are its own, from EllesmereUIOptions'
-- Nameplates_Options\FriendlyPage_Options.lua: the "Show Friendly NPC
-- Nameplates" toggle and the Friendly Nameplate Style dropdown's Name Only /
-- Nameplate branch, including coming back from Blizzard Default. Its module
-- namespace is reached the way its own options reach it,
-- EllesmereUI._ModuleNS.EllesmereUINameplates.
--
-- Nameplate CVars are protected in combat, so both switches refuse there --
-- its own rows defer the same work to combat's end.

local AniMods = _G.AniMods

local FriendlyPlates = {
    title = "Friendly Plates",
    description = "Quick switches for friendly NPC nameplates and their style.",
    dbKey = "friendlyPlates",
    category = "At a Click",
    conditions = {
        { text = "EllesmereUINameplates loaded",
          help = "These are EllesmereUINameplates' own two settings, switched "
              .. "from a data bar. It re-applies them on every zone change, so "
              .. "they have to be changed through it rather than around it.",
          met = function() return AniMods.IsAddOnLoaded("EllesmereUINameplates") end },
    },
}

local Broker = AniMods.Broker
local OWNER = "EllesmereUINameplates"  -- the owner tag its own SetCVar calls carry

local ldbObject
local popup

local function ModuleDB()
    AniModsDB.friendlyPlates = AniModsDB.friendlyPlates or {}
    return AniModsDB.friendlyPlates
end

-- Its namespace and profile, by shape: the pieces called below have to be
-- there, and a partial or renamed install reads as absent.
local function NP()
    local EUI = _G.EllesmereUI
    local mods = type(EUI) == "table" and EUI._ModuleNS
    local ns = type(mods) == "table" and mods.EllesmereUINameplates
    if type(ns) ~= "table" or type(ns.UpdateFriendlyNameplateSystem) ~= "function" then return nil end
    local profile = type(ns.db) == "table" and ns.db.profile
    if type(profile) ~= "table" then return nil end
    return ns, profile, EUI
end

local function SetCVar(EUI, cvar, value)
    _G.pcall(EUI.SetCVar, cvar, value, OWNER)
end

local function NPCsOn()
    local _, profile = NP()
    return profile and profile.showFriendlyNPCs == true or false
end

-- "blizzard", "nameonly" or "plate" -- its StyleOf.
local function Style()
    local _, profile = NP()
    if not profile then return nil end
    if profile.showFriendlyPlayers == false then return "blizzard" end
    return profile.friendlyNameOnly ~= false and "nameonly" or "plate"
end

local STYLE_LABEL = { blizzard = "Blizzard", nameonly = "Names", plate = "Bars" }

local function InInstance()
    local _, kind = _G.GetInstanceInfo()
    return kind == "party" or kind == "raid" or kind == "scenario" or kind == "arena" or kind == "pvp"
end

local function Refresh()
    FriendlyPlates.Update()
    if AniMods.RefreshUI then AniMods.RefreshUI() end
end

-- Its namespace, profile and EllesmereUI when a change may be made now; nil
-- after saying why not.
local function Ready()
    if _G.InCombatLockdown() then
        AniMods.Print("Nameplate settings can't be changed in combat.")
        return nil
    end
    local ns, profile, EUI = NP()
    if not ns then
        AniMods.Print("EllesmereUINameplates isn't ready.")
        return nil
    end
    return ns, profile, EUI
end

-- Its "Show Friendly NPC Nameplates" setValue.
local function SetNPCs(on)
    local ns, profile, EUI = Ready()
    if not (ns and profile and EUI) then return end
    profile.showFriendlyNPCs = on
    SetCVar(EUI, "nameplateShowFriendlyNPCs", on and 1 or 0)
    SetCVar(EUI, "nameplateShowFriendlyNpcs", on and 1 or 0)
    ns.UpdateFriendlyNameplateSystem()
    Refresh()
end

-- Its Friendly Nameplate Style SetStyle, the Name Only / Nameplate branch.
local function SetStyle(nameOnly)
    local ns, db, EUI = Ready()
    if not (ns and db and EUI) then return end
    local wasBlizzard = db.showFriendlyPlayers == false
    db.friendlyNameOnly = nameOnly
    if wasBlizzard then
        db.showFriendlyPlayers = true
        -- Back from Blizzard Default: the friendly player CVars its load pass
        -- skips under that style, and the visibility it is allowed to force.
        if ns.ForceFriendlyPlayerCVarsOn then ns.ForceFriendlyPlayerCVarsOn() end
        if not _G.GetCVarBool("nameplateForceShowUnitName") then
            SetCVar(EUI, "UnitNameFriendlyPlayerName", 1)
        end
        SetCVar(EUI, "nameplateShowOnlyNameForFriendlyPlayerUnits", nameOnly and 1 or 0)
        SetCVar(EUI, "ShowClassColorInFriendlyNameplate", (db.classColorFriendly ~= false) and 1 or 0)
    else
        SetCVar(EUI, "nameplateShowOnlyNameForFriendlyPlayerUnits", nameOnly and 1 or 0)
        if nameOnly and ns.ForceFriendlyPlayerCVarsOn then ns.ForceFriendlyPlayerCVarsOn() end
    end
    if ns.FriendlyNameClassCVar then
        SetCVar(EUI, "nameplateUseClassColorForFriendlyPlayerUnitNames", ns.FriendlyNameClassCVar(db))
    end
    ns.UpdateFriendlyNameplateSystem()
    if wasBlizzard and ns.RefreshStackingMotion then ns.RefreshStackingMotion() end
    Refresh()
end

local function ToggleNPCs() SetNPCs(not NPCsOn()) end

-- Names <-> Bars; from Blizzard Default, Bars (the point of the switch).
local function ToggleStyle() SetStyle(Style() == "plate") end

-- ---------------------------------------------------------------------------
-- Broker
-- ---------------------------------------------------------------------------

function FriendlyPlates.Update()
    if not ldbObject then return end
    local on, style = NPCsOn(), Style()
    Broker.SetText(ldbObject, Broker.BuildText(ModuleDB, {
        { text = "NPC", color = on and "44ff44" or "888888" },
        { text = STYLE_LABEL[style] or "?", color = style == "plate" and "44ff44" or "cccccc" },
    }))
end

local function ShowTooltip(tt)
    tt:AddLine("Friendly Nameplates", 1, 0.82, 0)
    if not NP() then
        tt:AddLine("EllesmereUINameplates isn't ready.", 1, 0.35, 0.35)
        return
    end
    tt:AddDoubleLine("Friendly NPCs", NPCsOn() and "Shown" or "Hidden", 0.7, 0.7, 0.7, 1, 1, 1)
    local style = Style()
    tt:AddDoubleLine("Style", style == "plate" and "Nameplate (health bar)"
        or style == "nameonly" and "Name Only" or "Blizzard Default", 0.7, 0.7, 0.7, 1, 1, 1)
    if InInstance() then
        tt:AddLine("EllesmereUI keeps friendly NPC plates off inside instances.", 1, 0.65, 0.25, true)
    end
    tt:AddLine(" ")
    tt:AddLine("Left-click: friendly NPC plates on/off", 0.6, 0.6, 0.6)
    tt:AddLine("Right-click: Name Only / Nameplate", 0.6, 0.6, 0.6)
    if _G.InCombatLockdown() then
        tt:AddLine("Blocked in combat", 1, 0.35, 0.35)
    end
end

local function ShowPopup(anchor)
    popup = popup or AniMods.W.Tooltip()
    popup:Clear()
    ShowTooltip(popup)
    popup:Show(anchor)
end

local function InitLDB()
    ldbObject = Broker.Register("AniModsFriendlyPlates", {
        label = "AniMods: Friendly Plates",
        OnClick = function(_, button)
            if button == "RightButton" then ToggleStyle() else ToggleNPCs() end
        end,
        OnEnter = ShowPopup,
        OnLeave = function() if popup then popup:Hide() end end,
        OnTooltipShow = ShowTooltip,
    })
end

-- ---------------------------------------------------------------------------
-- Status panel
-- ---------------------------------------------------------------------------

function FriendlyPlates:GetInfoRows()
    local rows = {}
    rows[#rows + 1] = { section = "Friendly nameplates" }
    rows[#rows + 1] = {
        label = "Show friendly NPC nameplates",
        get   = NPCsOn,
        set   = function(v) SetNPCs(v and true or false) end,
        help  = "EllesmereUINameplates' own setting of that name. Inside an "
             .. "instance it keeps them off regardless; the setting applies "
             .. "again as you leave.",
    }
    rows[#rows + 1] = {
        label = "Health bars (Nameplate style)",
        get   = function() return Style() == "plate" end,
        set   = function(v) SetStyle(not v) end,
        help  = "EllesmereUINameplates' Friendly Nameplate Style: on is "
             .. "Nameplate, off is Name Only. It covers friendly players as well "
             .. "as NPCs -- the two share the one style.",
    }
    for _, row in ipairs(Broker.SectionRows(ModuleDB, FriendlyPlates.Update, "AniModsFriendlyPlates")) do
        rows[#rows + 1] = row
    end
    return rows
end

-- ---------------------------------------------------------------------------
-- Lifecycle
-- ---------------------------------------------------------------------------

function FriendlyPlates:Enable()
    InitLDB()
    -- A zone change can be where EllesmereUI re-derives these, and its options
    -- panel can change them too; the widget re-reads on both rather than
    -- trusting what it last wrote.
    local watcher = _G.CreateFrame("Frame")
    watcher:RegisterEvent("PLAYER_ENTERING_WORLD")
    watcher:RegisterEvent("CVAR_UPDATE")
    watcher:SetScript("OnEvent", function(_, event, cvar)
        if event == "CVAR_UPDATE" and not (cvar and (
            _G.strcmputf8i(cvar, "nameplateShowFriendlyNpcs") == 0
            or _G.strcmputf8i(cvar, "nameplateShowOnlyNameForFriendlyPlayerUnits") == 0)) then
            return
        end
        FriendlyPlates.Update()
    end)
    AniMods.W.OnReady(FriendlyPlates.Update)
end

function FriendlyPlates:SetEnabled()
    return true
end

AniMods.RegisterModule("FriendlyPlates", FriendlyPlates)
