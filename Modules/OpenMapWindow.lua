-- OpenMapWindow
-- Two looks for OpenMap's windowed map: pinned open, and floating without its
-- window border.
--
-- OpenMap draws its stitched world inside Blizzard's WorldMapFrame and leaves
-- the window itself a Blizzard UI panel on purpose. Its Window.lua records
-- why: 0.7.0-0.7.5 kept the map open by putting it in UISpecialFrames and
-- marking it editModeManuallyShown, and because the map holds protected frames
-- (the group members' pins), those values tainted the game's closing code --
-- in combat the map's Hide was blocked and neither Escape nor M closed it.
-- So nothing here writes to the panel manager, UISpecialFrames or the map's
-- panel attributes. Both features are made from hooks and alpha.
--
-- ── Pinned ───────────────────────────────────────────────────────────────────
--
-- What closes the map without being asked to is CloseWindows -- Escape's
-- CloseAllWindows, and the game's own close-everything on loss of control.
-- It closes the left panel (the map) FIRST and then the centre, right and
-- special frames, so at the moment the map's OnHide fires inside it, those
-- others are still up. That is the test: if anything else was open, this
-- Escape was for that, and the map is put back (ShowUIPanel, the game's own
-- way to open a panel, one frame later). If the map was the only thing open,
-- Escape was for the map and it closes as usual -- so Escape still reaches the
-- game menu after it.
--
-- M, the map's close button, and another window taking the map's place are
-- not CloseWindows and are left alone: those are asking for it to go. A put
-- back that lands in combat waits for combat to end -- the map's protected
-- pins make opening it then the same risk as closing it.
--
-- Bags are the one thing the test can't see: CloseAllWindows closes them
-- before CloseWindows starts, so map + bags + Escape closes both.
--
-- ── Floating ─────────────────────────────────────────────────────────────────
--
-- The window's art made invisible -- its nine-slice border, backdrop, title
-- strip, portrait and inset edges -- with SetAlpha(0), not Hide: Blizzard
-- shows and re-borders these itself (SetBorder on maximize/minimize,
-- SetPortraitShown), and alpha survives all of that without a fight. The close
-- and maximize buttons stay: they are how a pinned map gets closed. OpenMap's
-- title-bar drag and corner grips are its own frames and keep working.
--
-- Both switches are also in OpenMap's own menu (Look tab), through
-- OpenMapAPI.RegisterMenuToggle.

local AniMods = _G.AniMods

local OpenMapWindow = {
    title = "OpenMap Window",
    description = "Keeps OpenMap's map open and drops its window border.",
    dbKey = "openMapWindow",
    category = "Addon Extras",
    conditions = {
        { text = "OpenMap loaded",
          help = "Both looks are for OpenMap's windowed map.",
          met = function() return AniMods.IsAddOnLoaded("OpenMap") end },
    },
}

local moduleEnabled = true

local function ModuleDB()
    AniModsDB.openMapWindow = AniModsDB.openMapWindow or {}
    return AniModsDB.openMapWindow
end

local function PinOn() return moduleEnabled and ModuleDB().pin ~= false end
local function FloatOn() return moduleEnabled and ModuleDB().float ~= false end

local function Map() return _G.WorldMapFrame end

local function Maximized()
    local map = Map()
    return map and map.IsMaximized and map:IsMaximized() or false
end

-- ---------------------------------------------------------------------------
-- Pinned
-- ---------------------------------------------------------------------------

local hidByClose = false     -- the map went down inside the current CloseWindows
local othersOpen = false     -- ... while something else was still up
local pendingReopen = false  -- a put back that combat is holding up

local function AnySpecialShown()
    for _, name in ipairs(_G.UISpecialFrames or {}) do
        local f = _G[name]
        if f and f.IsShown and f:IsShown() then return true end
    end
    return false
end

local function OtherPanelsOpen()
    local GetUIPanel = _G.GetUIPanel
    return (GetUIPanel("center") or GetUIPanel("right") or GetUIPanel("doublewide")
        or GetUIPanel("fullscreen")) and true or AnySpecialShown()
end

local function Reopen()
    local map = Map()
    if not map or map:IsShown() or not PinOn() then return end
    if _G.InCombatLockdown() then
        pendingReopen = true
        return
    end
    _G.ShowUIPanel(map)
end

-- Whether this OnHide is running inside CloseWindows. A pre-hook on it can't
-- be had without replacing a secure global, so the call stack is asked
-- instead -- once per map close, which is rare. ("CloseAllWindows" does not
-- contain the plain name, and calls CloseWindows anyway.)
local function InsideCloseWindows()
    local stack = _G.debugstack(2, 30, 0) or ""
    return stack:find("CloseWindows", 1, true) ~= nil
end

local function InstallPin()
    local map = Map()
    map:HookScript("OnHide", function()
        if InsideCloseWindows() then
            hidByClose = true
            othersOpen = OtherPanelsOpen()
        end
    end)

    -- Post-hook: CloseWindows has finished, every window it was going to close
    -- is closed, and the map can be put back without it being closed again.
    _G.hooksecurefunc("CloseWindows", function()
        local reopen = hidByClose and othersOpen
        hidByClose, othersOpen = false, false
        if reopen and PinOn() and not Maximized() then
            _G.C_Timer.After(0, Reopen)
        end
    end)
end

-- ---------------------------------------------------------------------------
-- Floating
-- ---------------------------------------------------------------------------

-- The art, by key. Resolved each pass: SetBorder can build a fresh nine-slice.
local function ArtPieces()
    local map = Map()
    local border = map and map.BorderFrame
    if not border then return {} end
    local pieces = {
        border.NineSlice, border.Bg, border.TitleContainer, border.PortraitContainer,
        border.TopTileStreaks, border.InsetBorderTop,
    }
    local nav = map.NavBar
    if nav then
        for _, key in ipairs({ "InsetBorderBottomLeft", "InsetBorderBottomRight",
            "InsetBorderBottom", "InsetBorderLeft", "InsetBorderRight" }) do
            pieces[#pieces + 1] = nav[key]
        end
    end
    return pieces
end

local function ApplyFloat()
    local alpha = FloatOn() and 0 or 1
    for _, piece in pairs(ArtPieces()) do
        if piece.SetAlpha then piece:SetAlpha(alpha) end
    end
end

local function InstallFloat()
    local map = Map()
    map:HookScript("OnShow", ApplyFloat)
    for _, method in ipairs({ "Maximize", "Minimize" }) do
        if map[method] then _G.hooksecurefunc(map, method, ApplyFloat) end
    end
    local border = map.BorderFrame
    if border and border.SetBorder then _G.hooksecurefunc(border, "SetBorder", ApplyFloat) end
end

-- ---------------------------------------------------------------------------
-- Settings
-- ---------------------------------------------------------------------------

local function RefreshMenu()
    local api = _G.OpenMapAPI
    if type(api) == "table" and type(api.RefreshMenuToggles) == "function" then
        _G.pcall(api.RefreshMenuToggles)
    end
    if AniMods.RefreshUI then AniMods.RefreshUI() end
end

local function SetPin(on)
    ModuleDB().pin = on and true or false
    RefreshMenu()
end

local function SetFloat(on)
    ModuleDB().float = on and true or false
    ApplyFloat()
    RefreshMenu()
end

local function RegisterMenu()
    local api = _G.OpenMapAPI
    if type(api) ~= "table" or type(api.RegisterMenuToggle) ~= "function" then return false end
    _G.pcall(api.RegisterMenuToggle, "AniMods", {
        id = "pin", label = "Keep the map open", tab = "look", section = "AniMods",
        get = function() return ModuleDB().pin ~= false end, set = SetPin,
    })
    _G.pcall(api.RegisterMenuToggle, "AniMods", {
        id = "float", label = "Floating window (no border)", tab = "look", section = "AniMods",
        get = function() return ModuleDB().float ~= false end, set = SetFloat,
    })
    return true
end

function OpenMapWindow:GetInfoRows()
    return {
        { section = "Window" },
        {
            label = "Keep the map open",
            get   = function() return ModuleDB().pin ~= false end,
            set   = SetPin,
            help  = "Escape closes your other windows and leaves the map up. With "
                 .. "only the map open, Escape closes it as usual. M and the close "
                 .. "button always close it. Windowed map only.",
        },
        {
            label = "Floating window (no border)",
            get   = function() return ModuleDB().float ~= false end,
            set   = SetFloat,
            help  = "The window's border, backdrop, title strip and portrait made "
                 .. "invisible. The close and maximize buttons stay, and OpenMap's "
                 .. "drag bar and corner grips keep working.",
        },
        {
            label = "In OpenMap's menu",
            state = type(_G.OpenMapAPI) == "table",
            help  = "Both switches are also in OpenMap's own menu, Look tab, "
                 .. "under AniMods.",
        },
    }
end

-- ---------------------------------------------------------------------------
-- Lifecycle
-- ---------------------------------------------------------------------------

function OpenMapWindow:Enable()
    moduleEnabled = true
    InstallPin()
    InstallFloat()
    RegisterMenu()

    local watcher = _G.CreateFrame("Frame")
    watcher:RegisterEvent("PLAYER_REGEN_ENABLED")
    watcher:SetScript("OnEvent", function()
        if pendingReopen then
            pendingReopen = false
            Reopen()
        end
    end)

    AniMods.W.OnReady(ApplyFloat)
end

-- Live: the hooks read the flags, so off just stops pinning and brings the
-- border back.
function OpenMapWindow:SetEnabled(on)
    moduleEnabled = on and true or false
    ApplyFloat()
    RefreshMenu()
    return true
end

AniMods.RegisterModule("OpenMapWindow", OpenMapWindow)
