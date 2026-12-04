-- AniMods
-- Personal grab-bag of small UI patches / QoL tweaks, cherry-picked from other
-- addons or written from scratch. Each patch lives in its own file under
-- Modules\ and registers itself with AniMods.RegisterModule(name, module).
--
-- A module is a table:
--   {
--     title       = "Display Name",              -- optional, defaults to name
--     description = "What this patch does.",      -- optional, shown in the UI
--     condition   = { requires = {...}, forbids = {...}, check = function() end },
--     Enable      = function(self) ... end,        -- called once if condition + user enabled
--   }
--
-- `condition` decides whether the patch is even applicable right now (e.g. "only
-- when NDui is NOT loaded" for a feature NDui already provides itself). It is
-- evaluated at PLAYER_LOGIN, once every addon that is going to load this session
-- has loaded, so IsAddOnLoaded() checks on other addons are reliable regardless
-- of load order.
--
--   requires = { "AddOnA", { name = "AddOnB", minVersion = "1.2.0" } }
--   forbids  = { "AddOnC" }
--   check    = function() return true end  -- arbitrary extra predicate, ANDed in
--
-- Most WoW UI hooks (hooksecurefunc, etc.) can't be cleanly undone at runtime, so
-- there is no Disable() contract — toggling a module off in the UI just skips its
-- Enable() next login/reload.

local ADDON_NAME = "AniMods"

AniMods = AniMods or {}
local AniMods = AniMods

local modules = {}   -- name -> module table, as registered
local status  = {}   -- name -> { title, description, conditionMet, errorTrace, userEnabled, active }
AniMods.status = status

local db

function AniMods.RegisterModule(name, module)
    modules[name] = module
end

-- AniMods' own voice in chat.
--
-- It was CALLED before it existed -- BarToggle's three failure paths and
-- PluginButtons' bad-command path all went through AniMods.Print, which nothing
-- defined, so every one of them would have thrown "attempt to call a nil value"
-- at the exact moment it was trying to explain why something had not worked.
--
-- One prefix, one colour, everywhere: ff8800, the orange in the icon. Severity
-- belongs in the words rather than in the colour, because three differently
-- coloured prefixes meant three different answers to what colour AniMods is --
-- and PluginButtons' scanner reads exactly that, the colour an addon prints its
-- own name in, to accent an addon's widget.
local PREFIX = "|cffff8800AniMods|r: "

function AniMods.Print(message)
    print(PREFIX .. tostring(message))
end

-- WoW's addon sandbox does not expose the `debug` table at all (confirmed:
-- indexing it is a nil-value error here), only specific whitelisted globals
-- like debugstack(). This combines the original error message with the call
-- stack from where it was thrown -- debugstack() only sees the stack, not the
-- message, so xpcall's message handler has to glue both together itself.
local function ErrorHandler(err)
    return tostring(err) .. "\n" .. (debugstack(2) or "")
end

-- ── AddOn / version helpers ───────────────────────────────────────────────────

-- C_AddOns only. The bare IsAddOnLoaded and GetAddOnMetadata were the pre-11.0
-- spelling and are gone from the current API; keeping them as a fallback meant
-- a wrong namespaced name would quietly take the dead path instead of erroring.
local function IsAddOnLoaded(name)
    return _G.C_AddOns.IsAddOnLoaded(name) and true or false
end
AniMods.IsAddOnLoaded = IsAddOnLoaded

local function GetAddOnVersion(name)
    return _G.C_AddOns.GetAddOnMetadata(name, "Version")
end
AniMods.GetAddOnVersion = GetAddOnVersion

-- Compares dot/number-separated version strings component-by-component,
-- numerically. Good enough for typical "1.2.3" / "12.1.0"-style addon versions.
-- Returns -1, 0, or 1. A missing version sorts lowest.
local function CompareVersions(a, b)
    if a == b then return 0 end
    if not a then return -1 end
    if not b then return 1 end
    local ia, ib = a:gmatch("%d+"), b:gmatch("%d+")
    while true do
        local na, nb = ia(), ib()
        if not na and not nb then return 0 end
        na, nb = tonumber(na) or 0, tonumber(nb) or 0
        if na ~= nb then return (na < nb) and -1 or 1 end
    end
end
AniMods.CompareVersions = CompareVersions

-- ── Client ────────────────────────────────────────────────────────────────────

-- WoW Forever (Blizzard's game type "camelot") is the retail 12.x engine and
-- API running vanilla content, so the same files load on both -- the .toc
-- lists both interface numbers. Forever reports a 1.60+ toc (16001), Classic
-- Era 115xx and retail 12xxxx, so the ranges never meet. Read off the toc
-- number rather than WOW_PROJECT_ID, the way EllesmereUI_ClientGate.lua does:
-- it is the one signal every Forever build has reported the same way.
--
-- The API surface is nearly identical (Blizzard_APIDocumentationGenerated on
-- the two branches differs by a few dozen store/Delves calls AniMods never
-- touches). What differs is the GAME: no Mythic+, no hero talents, no saved
-- talent loadouts, and spec switching is classic dual spec (spec groups)
-- rather than SetSpecialization. Modules built on those take RETAIL_ONLY.
local INTERFACE = select(4, _G.GetBuildInfo())
AniMods.IS_FOREVER = INTERFACE >= 16000 and INTERFACE < 20000

-- A condition entry, shared so every retail-only module says it the same way.
-- Hard, not soft: there is nothing to "run anyway" against on a client that
-- lacks the system the module is about.
AniMods.RETAIL_ONLY = {
    text = "Retail client",
    help = "Built on a retail-only system. WoW Forever runs the same engine "
        .. "but not this part of the game.",
    met  = function() return not AniMods.IS_FOREVER end,
}

-- ── Event coalescing ──────────────────────────────────────────────────────────

-- Wraps `fn` so that a burst of calls collapses into a single deferred call on
-- the next frame.
--
-- The problem this solves: several of the events modules care about are not
-- "something changed" notifications but per-item ones, fired once per affected
-- unit/friend/member. BN_FRIEND_INFO_CHANGED fires for every friend whose
-- status, AFK flag or rich-presence text moves -- dozens of times within a
-- second or two at login -- and GROUP_ROSTER_UPDATE fires repeatedly while a
-- raid fills. Recomputing on each one does the same expensive walk N times to
-- reach exactly the state the last one would have produced on its own.
--
-- C_Timer.After(0, ...) runs on the next frame, so the whole burst is answered
-- once, after it has finished, with no added latency a player could see. This
-- is a one-shot per burst, NOT a poll: nothing is scheduled while idle.
-- The deferred body is built ONCE per coalescer, not once per burst. Building
-- it inside the scheduler (the obvious way) allocates a closure every time a
-- burst starts -- and bursts are the frequent case this exists to handle, so
-- the helper that avoids N walks was itself producing garbage on the same
-- schedule. Nothing about the closure varies between bursts, so there is
-- nothing to rebuild.
-- `delay` waits longer than the next frame, for the case where the burst
-- finishing is not the same moment as the data being readable. Some of
-- Blizzard's derived metadata is recomputed from a state that the events
-- themselves are announcing changes to, and is wrong until every one of them
-- has landed -- C_EquipmentSet's isEquipped is the one that led to this: it is
-- worked out from what you are wearing, so it still names the OLD set while a
-- swap is in flight. EllesmereUIBlizzardSkin waits 0.3s before reading it, for
-- the same reason and by the same discovery.
--
-- Use it only where the wait is a documented property of the data. Everywhere
-- else the default is right: a burst is over by the next frame, and a delay
-- would be latency in exchange for nothing.
function AniMods.Coalesce(fn, delay)
    local scheduled = false
    local run = function()
        scheduled = false
        fn()
    end
    return function()
        if scheduled then return end
        scheduled = true
        C_Timer.After(delay or 0, run)
    end
end

-- ── Conditions ────────────────────────────────────────────────────────────────

-- A module's `conditions` are not documentation: every one of them gates
-- whether it runs. Two kinds, and the kind decides the consequence:
--
--   REQUIRED (the default)  unmet -> the module is inactive. It genuinely
--                           cannot work.
--   soft = true             unmet -> inactive, but "Run anyway" is offered.
--                           An advisory the user may overrule. AniMods' own
--                           data bar is the case: "you already have a data
--                           bar" is worth saying, not worth blocking on.
--
-- There was briefly a third kind, `optional = true`, for something that
-- enables PART of a module -- EllesmereUIQoL and GroupRoles' docked badge.
-- It was a category error. A condition answers "may this module run", and an
-- entry that can never change that answer does not belong in the list: it
-- made a gating checklist carry a row that never gates, and needed its own
-- badge vocabulary (In use / Not found) to avoid claiming something was
-- broken when nothing was.
--
-- Per-FEATURE availability belongs with the feature instead, which is where
-- it already was: GroupRoles' Integration section reports "Docked to
-- EllesmereUI icon" beside the docked badge's own settings, and a broker's
-- availability is reported by Broker.SectionRows next to the broker's display
-- options. Both say more than the condition row did -- not just whether the
-- host is installed, but whether the feature actually attached -- and both sit
-- next to the controls they govern.
--
-- Each entry's `text` is phrased as a STATEMENT that is true or false --
-- "EllesmereUI loaded", "NDui chat module off" -- which is what makes the
-- panel's Yes / No badge read correctly against it, and what the name
-- `conditions` is describing. It was `dependencies` first, a noun for the
-- things rather than for the claims being made about them.
--
-- "loaded", not "installed": these are all AniMods.IsAddOnLoaded checks, and an
-- addon that is installed but switched off in the addon list is not loaded. The
-- panel would otherwise tell someone an addon they can see on disk is "not
-- installed".
--
-- Returns:
--   allMet   every condition is satisfied
--   hardMet  every REQUIRED one is satisfied
--   firstUnmet  text of the first failure, for the inactive reason
--
-- Entries with no `met` never fail.
function AniMods.EvaluateConditions(deps)
    if type(deps) ~= "table" then return true, true, nil end

    local allMet, hardMet, firstUnmet = true, true, nil
    for _, dep in ipairs(deps) do
        if dep.met then
            local ok, result = pcall(dep.met)
            if not (ok and result) then
                allMet = false
                firstUnmet = firstUnmet or dep.text
                if not dep.soft then hardMet = false end
            end
        end
    end
    return allMet, hardMet, firstUnmet
end

-- Whether a module may run given its conditions and the user's override.
-- Forcing can only ever get past SOFT failures -- an unmet hard condition
-- means the module genuinely cannot work, so the override stays unavailable
-- rather than letting it fail loudly.
local function ConditionsSatisfied(module, deps, forced)
    local allMet, hardMet = AniMods.EvaluateConditions(deps)
    if allMet then return true end
    if forced and module.forceable and hardMet then return true end
    return false
end

-- ── Module lifecycle ──────────────────────────────────────────────────────────

local function InitModules()
    -- Sorted, not pairs(): module Enable() order should be deterministic.
    -- Nothing here depends on another module today, but if that ever changes
    -- (or two modules ever touch the same Blizzard frame), a hash-order init
    -- would make the resulting bug intermittent and near-impossible to
    -- reproduce.
    local names = {}
    for name in pairs(modules) do names[#names + 1] = name end
    table.sort(names)

    for _, name in ipairs(names) do
        local module = modules[name]

        local userEnabled
        if module.essential then
            -- Not switchable, and not stored: a saved `false` from before a
            -- module became essential must not keep it off.
            userEnabled = true
        else
            userEnabled = db.modules[name]
            if userEnabled == nil then
                userEnabled = true -- default: on
                db.modules[name] = true
            end
        end

        db.forced = db.forced or {}
        local forced = db.forced[name] == true

        -- `conditions` is the only gate now.
        --
        -- There used to be a second one, `condition`, with requires/forbids/
        -- check fields -- and by the end its only two users were duplicating
        -- their `conditions` entry inside it, so the same predicate was
        -- written twice per module with nothing keeping the copies in step.
        -- Everything it expressed is a condition with a `met` function, which
        -- is what `conditions` already is, so it is gone rather than kept as
        -- a second way to say the same thing.
        -- No "needs: <x>" reason string any more. It repeated, in prose, the
        -- one thing the panel's Conditions card already states as a row: the
        -- card names the claim, the badge answers it, and the "?" explains it.
        -- A second rendering of the first unmet entry said strictly less and
        -- sat right underneath the first.
        --
        -- firstUnmet is still returned by EvaluateConditions -- it costs
        -- nothing and is the obvious thing to want if a caller outside the
        -- panel ever needs to explain a refusal in one line.
        local depsAllMet, depsHardMet = AniMods.EvaluateConditions(module.conditions)
        local runnable = ConditionsSatisfied(module, module.conditions, forced)

        local active = false
        local ranEnable = false
        local errorTrace
        if runnable and userEnabled and not module.Enable then
            -- A module with nothing to run at login (registration alone is
            -- its whole job) is active, not failed -- without this it would
            -- fall through to the UI's "Failed" state with no error to show.
            active = true
        elseif runnable and userEnabled then
            -- xpcall (not pcall) so ErrorHandler runs while the stack is
            -- still live: that's what makes debugstack() useful here, rather
            -- than just the "file:line: message" a caught pcall error gives
            -- you after the stack has already unwound.
            local ok, err = xpcall(module.Enable, ErrorHandler, module)
            if ok then
                active = true
                -- Records that this module actually started this session,
                -- which is what makes a later live toggle meaningful --
                -- SetEnabled resumes something running, it cannot start
                -- something that never ran.
                ranEnable = true
            else
                -- ErrorHandler joins "<message>\n<stack>". Only the trace is
                -- stored: the panel takes the part before the first newline for
                -- its inline line and keeps the whole thing for the Show Error
                -- button, so splitting it here as well would be two owners of
                -- one string.
                errorTrace = err
            end
        end

        status[name] = {
            module          = module, -- reference for any future per-module UI needs
            title           = module.title or name,
            -- Sidebar sort key. Everything defaults to 100 and therefore
            -- sorts by title; only General claims a lower number, so the
            -- addon's own settings sit above the patches rather than
            -- alphabetically among them.
            order           = module.order or 100,
            -- Which sidebar group it sits under. Nil means ungrouped, which
            -- puts it above every heading -- General's place, and nowhere else.
            category        = module.category,
            essential       = module.essential == true,
            description     = module.description,
            conditions      = module.conditions, -- { text, met, soft, help } entries
            conditionMet    = runnable,
            errorTrace      = errorTrace,
            userEnabled     = userEnabled,
            active          = active,
            ranEnable       = ranEnable,
            -- Condition state, read by the panel's header: whether the
            -- force-active override should be offered at all (forceable),
            -- whether it would help (depsHardMet), and where it stands.
            forceable       = module.forceable == true,
            forced          = forced,
            depsAllMet      = depsAllMet,
            depsHardMet     = depsHardMet,
            -- Whether the on/off switch takes effect immediately. Read by the
            -- panel to decide whether to offer a reload.
            liveToggle      = (not module.Enable) or (ranEnable and module.SetEnabled ~= nil),
        }
    end

    if AniMods.RefreshUI then AniMods.RefreshUI() end
end

-- Used by the UI panel and by the enable/disable slash commands.
--
-- Returns true when the change took effect immediately, false when it is
-- saved but needs a reload. The caller uses that to decide whether to offer
-- one -- prompting for every toggle trains people to dismiss the prompt, so
-- it has to be accurate.
--
-- A module can be toggled live only if it says so, by defining
-- SetEnabled(self, on). That is a capability declaration rather than a flag
-- to keep in sync: a module that can genuinely stop has to implement the
-- stopping somewhere, and this is that somewhere.
--
-- Most cannot, and the reason is structural rather than laziness --
-- hooksecurefunc has no inverse in the WoW API, and a LibDataBroker object,
-- once registered, cannot be withdrawn. Modules built out of those two things
-- are only fully switchable at load.
--
-- Turning a module ON also needs a reload when its Enable() never ran this
-- session: SetEnabled resumes a module that started, it cannot retroactively
-- start one that did not.
function AniMods.SetModuleEnabled(name, enabled)
    local module = modules[name]
    if not module then return false end

    enabled = enabled and true or false
    db.modules[name] = enabled

    local entry = status[name]
    if entry then entry.userEnabled = enabled end

    local applied = false
    if not module.Enable then
        -- Nothing ever ran, so there is nothing to start or stop.
        applied = true
    elseif entry and entry.ranEnable and module.SetEnabled then
        local ok, err = pcall(module.SetEnabled, module, enabled)
        if ok then
            applied = true
            entry.active = enabled and entry.conditionMet and true or false
        elseif err then
            geterrorhandler()(err)
        end
    end

    if AniMods.RefreshUI then AniMods.RefreshUI() end
    return applied
end

-- ── Saved-variable migrations ─────────────────────────────────────────────────

-- Renaming a module changes two keys the saved variables are indexed by: its
-- entry in db.modules (the enabled flag) and its own settings sub-table. Both
-- are moved here rather than left to default, so a rename never silently
-- resets someone's configuration.
--
-- Each migration only ever runs when the old key is present and the new one
-- is not, so it is a no-op on every login after the first, and safe if a
-- module is later renamed again.
local MODULE_RENAMES = {
    -- oldModuleName -> { newModuleName, oldDBKey, newDBKey }
    RaidComposition = { "GroupRoles", "raidComposition", "groupRoles" },
    -- CharStats was a module of its own before it turned out to be what it
    -- always was: the two rows EllesmereUI's stats block is missing. It moved
    -- into EllesmereUI Misc as an entry, which is a rename of both its module
    -- name and its settings key.
    CharStats       = { "EllesmereUIMisc", "charStats", "euiMisc" },
}

local function MigrateRenames()
    for oldName, spec in pairs(MODULE_RENAMES) do
        local newName, oldKey, newKey = spec[1], spec[2], spec[3]

        if db.modules[oldName] ~= nil then
            if db.modules[newName] == nil then
                db.modules[newName] = db.modules[oldName]
            end
            db.modules[oldName] = nil
        end

        if db[oldKey] ~= nil then
            if db[newKey] == nil then
                db[newKey] = db[oldKey]
            end
            db[oldKey] = nil
        end
    end
end

-- ── Saved-variable hygiene ───────────────────────────────────────────────────

-- Settings outlive the code that read them. A module that is renamed, removed,
-- or split leaves its sub-table behind, and its entry in db.modules with it --
-- so the saved table slowly fills with keys nothing will ever look at again.
--
-- AniMods owns two top-level keys itself; every other one belongs to a module,
-- which says so by declaring `dbKey`. DECLARED, not derived: the obvious
-- derivation (lowercase the module name's first letter) gives `nSRTMisc` for
-- NSRTMisc and never had a hope with the old `euiMisc`, and a wrong guess here
-- does not misreport anything -- it deletes live settings.
local CORE_DB_KEYS = { modules = true, forced = true }

-- What the saved table holds that nothing owns any more. Split three ways
-- because they are three different leavings: a settings sub-table, an
-- enabled flag, and a forced flag.
function AniMods.FindUnusedDB()
    local owned = {}
    for key in pairs(CORE_DB_KEYS) do owned[key] = true end
    for _, module in pairs(modules) do
        if module.dbKey then owned[module.dbKey] = true end
    end

    local out = { settings = {}, enabled = {}, forced = {} }
    for key in pairs(db) do
        if not owned[key] then out.settings[#out.settings + 1] = key end
    end
    for name in pairs(db.modules or {}) do
        if not modules[name] then out.enabled[#out.enabled + 1] = name end
    end
    for name in pairs(db.forced or {}) do
        if not modules[name] then out.forced[#out.forced + 1] = name end
    end

    table.sort(out.settings)
    table.sort(out.enabled)
    table.sort(out.forced)
    return out
end

-- Never automatic. A module commented out of the .toc for an afternoon looks
-- exactly like one deleted for good, and pruning at login would throw its
-- settings away the first time that happened -- silently, and on the login
-- where the player least expects to lose anything. The panel lists what would
-- go and the player presses the button.
function AniMods.PruneDB()
    local unused = AniMods.FindUnusedDB()
    for _, key in ipairs(unused.settings) do db[key] = nil end
    for _, name in ipairs(unused.enabled) do db.modules[name] = nil end
    for _, name in ipairs(unused.forced) do db.forced[name] = nil end
    return unused
end

-- Runs a module despite unmet SOFT conditions. Saved but not applied until
-- reload, for the same reason enabling is: Enable() already ran or did not.
function AniMods.SetModuleForced(name, forced)
    if not modules[name] then return false end
    db.forced = db.forced or {}
    db.forced[name] = forced and true or false
    if status[name] then status[name].forced = forced and true or false end
    if AniMods.RefreshUI then AniMods.RefreshUI() end
    return false
end

-- ── Events ─────────────────────────────────────────────────────────────────

local eventFrame = CreateFrame("Frame")
eventFrame:RegisterEvent("ADDON_LOADED")
eventFrame:RegisterEvent("PLAYER_LOGIN")
eventFrame:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" and arg1 == ADDON_NAME then
        AniModsDB = AniModsDB or {}
        AniModsDB.modules = AniModsDB.modules or {}
        db = AniModsDB
        MigrateRenames()
        eventFrame:UnregisterEvent("ADDON_LOADED")

    elseif event == "PLAYER_LOGIN" then
        -- Every addon that will load this session has loaded by now, so
        -- IsAddOnLoaded() checks against other addons are reliable here
        -- regardless of alphabetical/dependency load order.
        InitModules()
        eventFrame:UnregisterEvent("PLAYER_LOGIN")
    end
end)

-- ── Slash commands ────────────────────────────────────────────────────────────

-- One command, one job: /ani opens the panel.
--
-- `list`, `enable` and `disable` are gone. They existed before the panel did
-- and duplicated it afterwards -- worse, they duplicated it badly: `list`
-- printed a state the sidebar's status dots already show at a glance, and
-- `enable`/`disable` wrote the same saved variable as the module switch while
-- reporting "/reload to apply" whether or not that was true, which the switch
-- now determines properly.
--
-- The parsing they needed is gone with them, including its own bug history
-- (a lowercased message once mangled module names).
_G.SLASH_ANIMODS1 = "/ani"
_G.SlashCmdList["ANIMODS"] = function()
    if AniMods.ToggleUI then AniMods.ToggleUI() end
end

-- ── Addon compartment ─────────────────────────────────────────────────────────

-- The minimap's addon-compartment dropdown, wired via ## AddonCompartmentFunc
-- (plus the OnEnter/OnLeave variants) in the .toc. The entry's icon is the
-- ## IconTexture we already ship, so this is what makes that icon reachable
-- rather than only visible in the AddOns list.
--
-- Contract, read off Blizzard's own AddonCompartment.lua rather than guessed:
--   _G[func](addonName, buttonName)   -- click
--   _G[func](addonName, menuButton)   -- OnEnter / OnLeave
--
-- Blizzard calls forceinsecure() before invoking these, deliberately: "Must
-- taint otherwise addons would be able to arbitrarily run global functions
-- untainted." So NOTHING PROTECTED MAY BE CALLED FROM HERE. Showing our own
-- non-secure panel is fine; anything touching secure frames or protected
-- actions would fail, and would fail only for players who opened it this way,
-- which is exactly the kind of bug that never reproduces.
--
-- Defined through _G rather than as bare globals, matching the SLASH_ pattern
-- above -- the assignment is then a table field rather than a new global,
-- which is what the linter wants to see.

-- Honours the General module's "Addon compartment entry" setting. Blizzard
-- builds the compartment list from .toc metadata at startup and gives addons
-- no way to withdraw an entry, so the entry always exists -- switching it off
-- makes it inert and says so, which is the closest thing available.
local function CompartmentEnabled()
    local g = AniModsDB and AniModsDB.general
    return not (g and g.compartment == false)
end

_G.AniMods_OnAddonCompartmentClick = function()
    if not CompartmentEnabled() then
        AniMods.Print("compartment entry is switched off in General. Use |cffffd700/ani|r.")
        return
    end
    if AniMods.ToggleUI then AniMods.ToggleUI() end
end

_G.AniMods_OnAddonCompartmentEnter = function(_, menuButton)
    if not menuButton then return end

    local active, total = 0, 0
    for _, entry in pairs(status) do
        total = total + 1
        if entry.active then active = active + 1 end
    end

    GameTooltip:SetOwner(menuButton, "ANCHOR_LEFT")
    GameTooltip:AddLine("AniMods", 1, 0.82, 0)
    -- The same count the panel's tab dots convey, so the compartment answers
    -- "is everything up?" without opening anything.
    GameTooltip:AddLine(("%d of %d modules active"):format(active, total), 0.8, 0.8, 0.8)
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("Click to open the panel", 0.6, 0.6, 0.6)
    GameTooltip:Show()
end

_G.AniMods_OnAddonCompartmentLeave = function()
    GameTooltip:Hide()
end
