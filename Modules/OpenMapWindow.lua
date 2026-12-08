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
-- Every close of the windowed map is put back one frame later (ShowUIPanel,
-- the game's own way to open a panel) unless it was ASKED for: M
-- (ToggleWorldMap), L (ToggleQuestLog) or the window's close button, each
-- post-hooked and all running in the same frame as the hide.
--
-- One more exception keeps Escape useful. CloseWindows (Escape's
-- CloseAllWindows) closes the left panel -- the map -- first and the others
-- after, so at the map's OnHide whatever else was open is still up. If
-- nothing was, that Escape was for the map, and it closes, so the next Escape
-- reaches the game menu. Bags are the blind spot: CloseAllWindows closes them
-- before CloseWindows starts, so map + bags + Escape closes both.
--
-- Not put back: when another window has taken the left slot (putting the map
-- back through the panel manager would close the window you just opened);
-- when it is hidden again within a second of a put back (something keeps
-- closing it, and a fight is worse than letting go); and the maximized map.
-- A put back that lands in combat waits for combat to end -- the map's
-- protected pins make opening it then the same risk as closing it.
--
-- (The first version recognized Escape from the call stack in OnHide. It
-- didn't work in game; the hide arrives through the panel manager's secure
-- delegate, and the order of hooks in one frame is the sturdier signal.)
--
-- ── Floating ─────────────────────────────────────────────────────────────────
--
-- With EllesmereUIBlizzardSkin, what you see is ITS shell, not Blizzard's art
-- (which it has already faded) -- the first version only touched Blizzard's
-- pieces and so changed nothing but a tint. Its shell is handled below.
--
-- Blizzard's art made invisible -- its nine-slice border, backdrop, title
-- strip, portrait and inset edges -- with SetAlpha(0), not Hide: Blizzard
-- shows and re-borders these itself (SetBorder on maximize/minimize,
-- SetPortraitShown), and alpha survives all of that without a fight.
--
-- And it is "the map only": the title row's controls (Blizzard's breadcrumb,
-- close and maximize buttons and help ring, OpenMap's search) are hidden and
-- kept hidden, and the 67px title band they sat in is given to the canvas. M
-- closes the map. OpenMap's tray and the quest log tab sit on the canvas's
-- edges and stay. Windowed map only.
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

local explicitClose = false  -- M, L or the close button asked for this close
local viaCloseWindows = false -- CloseWindows (Escape) ran in the same frame
local othersOpen = false     -- something besides the map was up when it hid
local deciding = false       -- a decision is queued for the next frame
local lastReopen = 0         -- GetTime() of the last put back
local pendingReopen = false  -- a put back that combat is holding up
local REOPEN_GUARD = 1       -- seconds: hidden again this soon after a put back = stop fighting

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
    -- A window that took the left slot is the one you just opened: putting
    -- the map back through the panel manager would close it again.
    local left = _G.GetUIPanel("left")
    if left and left ~= map then return end
    lastReopen = _G.GetTime()
    _G.ShowUIPanel(map)
end

-- One frame after the map hid, everything that happened in that frame is in:
-- an explicit close's hook, CloseWindows' post-hook, OpenMap's own hide-and-
-- show (which leaves the map shown again).
local function Decide()
    deciding = false
    local map = Map()
    local explicit, escape, others = explicitClose, viaCloseWindows, othersOpen
    explicitClose, viaCloseWindows, othersOpen = false, false, false
    if not map or map:IsShown() or not PinOn() or explicit then return end
    -- Escape with nothing else open was for the map.
    if escape and not others then return end
    -- Hidden again right after a put back: something keeps closing it, and a
    -- fight is worse than letting it go.
    if _G.GetTime() - lastReopen < REOPEN_GUARD then return end
    Reopen()
end

-- Only while a decision is queued: these run on opening too (M opens the map
-- as well as closing it), and a flag left over from that would excuse the
-- next unasked-for close.
local function MarkExplicit()
    if deciding then explicitClose = true end
end

local function InstallPin()
    local map = Map()
    -- The map's maximized state is Blizzard's to manage; pinning is for the
    -- window. Read when it hides, since the hide itself can change it.
    local wasMaximized = false
    map:HookScript("OnShow", function() wasMaximized = Maximized() end)
    map:HookScript("OnHide", function()
        if not PinOn() or wasMaximized then return end
        -- The others are still up at this moment even inside CloseWindows: it
        -- closes the left panel (the map) first.
        othersOpen = OtherPanelsOpen()
        if not deciding then
            deciding = true
            _G.C_Timer.After(0, Decide)
        end
    end)

    -- The ways of asking for the map to close. Post-hooks all run in the same
    -- frame as the hide, before Decide.
    _G.hooksecurefunc("ToggleWorldMap", MarkExplicit)
    _G.hooksecurefunc("ToggleQuestLog", MarkExplicit)
    local close = map.BorderFrame and map.BorderFrame.CloseButton
    if close then close:HookScript("OnClick", MarkExplicit) end
    _G.hooksecurefunc("CloseWindows", function()
        if deciding then viaCloseWindows = true end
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

-- EllesmereUIBlizzardSkin's shell on the map, when it has built one. Its
-- Skin_WorldMap fades Blizzard's art above (so those alone change nothing you
-- can see) and draws a shell of its own: a backdrop texture, a black overlay,
-- a Modern-style fill and a title bar on WorldMapFrame itself, and an overlay
-- frame (atlasBorderFrame) carrying the window border. It keeps them in its
-- window engine's per-frame data, reached the way its own files reach it:
-- the module namespace's WSkin.FFD.
local function EUIShell()
    local EUI = _G.EllesmereUI
    local mods = type(EUI) == "table" and EUI._ModuleNS
    local ns = type(mods) == "table" and mods.EllesmereUIBlizzardSkin
    local wskin = type(ns) == "table" and ns.WSkin
    local ffd = type(wskin) == "table" and wskin.FFD
    local map = Map()
    local d = type(ffd) == "table" and map and ffd[map]
    return type(d) == "table" and d or nil
end

-- Blizzard's pieces, faded for the bare view and given back the alpha they
-- HAD -- not 1. Under EllesmereUIBlizzardSkin they were already at 0 (its
-- FadeRegions), and putting them back at 1 drew Blizzard's window over its
-- skin, which is what the full view looked like before this.
local savedAlpha = {}
local function ApplyArt(float)
    for _, piece in pairs(ArtPieces()) do
        if piece.SetAlpha then
            if float then
                if savedAlpha[piece] == nil then savedAlpha[piece] = piece:GetAlpha() end
                piece:SetAlpha(0)
            elseif savedAlpha[piece] ~= nil then
                piece:SetAlpha(savedAlpha[piece])
                savedAlpha[piece] = nil
            end
        end
    end
end

-- Its textures are hidden rather than faded: its style refresh re-sets their
-- alpha (ApplyShellStyle), but never shows or hides them. The border frame is
-- faded: its painter re-points and re-colors it, and leaves its alpha alone.
local SHELL_TEXTURES = { "bg", "bgOverlay", "modernBg", "topBar" }
local hiddenShell = {}

local function ApplyEUIShell(float)
    local d = EUIShell()
    if not d then return end
    for _, key in ipairs(SHELL_TEXTURES) do
        local tex = d[key]
        if tex then
            if float then
                if tex:IsShown() then tex:Hide(); hiddenShell[tex] = true end
            elseif hiddenShell[tex] then
                tex:Show(); hiddenShell[tex] = nil
            end
        end
    end
    local border = d.atlasBorderFrame
    if border and border.SetAlpha then border:SetAlpha(float and 0 or 1) end
end

-- ── The title band ──────────────────────────────────────────────────────────
--
-- Floating is "the map only": no title row, no breadcrumb, no window buttons
-- (M closes it). The canvas then also takes the 67px band they sat in --
-- Blizzard's TitleCanvasSpacerFrame, whose bottom edge the canvas hangs from.
-- OpenMap's tray and the quest log tab are on the canvas's edges and stay.

-- OpenMap's title-bar search keeps its frames to itself (Nav.lua's local
-- holder). It is the map's child frame holding a SearchBoxTemplate edit box,
-- and is found that way, once.
local searchHolder
local function SearchHolder(map)
    if searchHolder then return searchHolder end
    for _, child in ipairs({ map:GetChildren() }) do
        for _, grand in ipairs({ child:GetChildren() }) do
            if grand.GetObjectType and grand:GetObjectType() == "EditBox" and grand.Instructions then
                searchHolder = child
                return child
            end
        end
    end
    return nil
end

-- The title band's controls. Each is hidden, and kept hidden by an OnShow
-- hook, because their owners show them again on their own schedule (OpenMap's
-- search on every refresh, Blizzard's buttons on a mode change).
local function ChromeFrames()
    local map = Map()
    local border = map and map.BorderFrame
    if not border then return {} end
    return {
        map.NavBar, border.CloseButton, border.MaximizeMinimizeFrame, border.Tutorial,
        border.PortraitContainer, SearchHolder(map),
        -- The map filter (the ▾ at the canvas's top right) and its pin button:
        -- Blizzard_WorldMap.lua's AddOverlayFrames stores both on the map
        -- (forever branch, lines 314 and 321); the annotations predate them.
        ---@diagnostic disable-next-line: undefined-field
        map.WorldMapTrackingOptionsButton, map.WorldMapTrackingPinButton,
    }
end

local hookedChrome = {}
local floatingNow = false   -- what ApplyFloat last decided, for the OnShow hooks

-- Not marked for showing again: only what was up when the bare view began is
-- put back. Something its owner showed meanwhile may be something a skin
-- keeps hidden (EllesmereUI hides the portrait Blizzard keeps re-showing), and
-- its owner shows it again itself if it wants it.
local function KeepHidden(frame)
    if floatingNow then frame:Hide() end
end

local function ApplyChrome(float)
    for _, frame in pairs(ChromeFrames()) do
        if frame.Hide then
            if not hookedChrome[frame] then
                hookedChrome[frame] = true
                frame:HookScript("OnShow", KeepHidden)
            end
            if float then
                if frame:IsShown() then frame:Hide(); hookedChrome[frame] = "hid" end
            elseif hookedChrome[frame] == "hid" then
                hookedChrome[frame] = true
                frame:Show()
            end
        end
    end
end

-- Blizzard's UpdateSpacerFrameAnchoring, with no band (its height is that
-- file's TITLE_CANVAS_SPACER_FRAME_HEIGHT, 67, here 0). Post-hooked, so every
-- time Blizzard lays the spacer out (quest log in or out, a resize) the band
-- comes off again, and then the canvas is fitted to its new size the way
-- Blizzard's own pass ends.
local function CollapseBand()
    local map = Map()
    if not (floatingNow and map and map.TitleCanvasSpacerFrame) then return end
    if _G.InCombatLockdown() and map:IsProtected() then return end
    local log = map.QuestLog
    local right = -3 - ((log and log:IsShown() and map.questLogWidth) or 0)
    map.TitleCanvasSpacerFrame:SetPoint("BOTTOMRIGHT", map, "TOPRIGHT", right, 0)
    if map.OnFrameSizeChanged then map:OnFrameSizeChanged() end
end

local function RestoreBand(map)
    if map.UpdateSpacerFrameAnchoring then map:UpdateSpacerFrameAnchoring() end
end

-- The quest log's side-panel toggle (the arrow at the map's bottom right)
-- doubles as the switch between the two views: log closed is the minimal
-- map, log open is the full window -- the log is a panel of the window, and
-- floating its rows over the world reads as a mistake rather than a look.
local function QuestLogOpen()
    local map = Map()
    local log = map and map.QuestLog
    return log and log:IsShown() or false
end

local function ApplyFloat()
    local map = Map()
    if not map then return end
    local float = FloatOn() and not Maximized() and not QuestLogOpen()
    local was = floatingNow
    floatingNow = float
    ApplyArt(float)
    ApplyEUIShell(float)
    ApplyChrome(float)
    if float then
        CollapseBand()
    elseif was then
        RestoreBand(map)
    end
end

-- Also a frame later: the skin may build or redo its shell in a show hook of
-- its own that runs after this one.
local function ApplyFloatSoon()
    ApplyFloat()
    _G.C_Timer.After(0, ApplyFloat)
end

local function InstallFloat()
    local map = Map()
    map:HookScript("OnShow", ApplyFloatSoon)
    for _, method in ipairs({ "Maximize", "Minimize" }) do
        if map[method] then _G.hooksecurefunc(map, method, ApplyFloatSoon) end
    end
    local border = map.BorderFrame
    if border and border.SetBorder then _G.hooksecurefunc(border, "SetBorder", ApplyFloat) end
    if map.UpdateSpacerFrameAnchoring then
        _G.hooksecurefunc(map, "UpdateSpacerFrameAnchoring", CollapseBand)
    end
    local log = map.QuestLog
    if log then
        log:HookScript("OnShow", ApplyFloat)
        log:HookScript("OnHide", ApplyFloat)
    end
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
            help  = "The map only: no border or backdrop, and no title row, "
                 .. "breadcrumb or window buttons -- the map takes their space. "
                 .. "OpenMap's buttons on the map's edges stay. M closes it. "
                 .. "The quest log's arrow at the bottom right switches views: "
                 .. "log open is the full window, log closed the bare map. "
                 .. "Windowed map only; the maximized map is left as it is.",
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
        -- The band can't be collapsed in combat (the map's protected pins
        -- lock its layout); a pass that came due then is done now.
        ApplyFloat()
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
