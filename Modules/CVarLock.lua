-- CVarLock
-- Holds chosen console variables at a fixed value: written at login, and
-- written back the moment anything else changes them.
--
-- The first and reason-for-being entry is overrideArchive, the CN client's
-- "反和谐" switch. 1 makes the client load the alternate (censored) data --
-- skeletons with flesh, no blood -- and 0 loads the normal data. Setting it
-- once is easy; what goes wrong is that it does not STAY set: a patch, a
-- settings reset or a repair rewrites it, and the first sign is the art.
--
-- Two addons here already write it, and neither is a lock: EllesmereUI_WindTools'
-- AntiOverride sets it once per login and NDui only in its first-run tutorial.
-- Neither notices a later change, and neither exists on WoW Forever. So this is
-- not a duplicate of either, and carries no condition against them -- writing
-- the same value twice at login is harmless.
--
-- ── Event-driven, not polled ─────────────────────────────────────────────────
--
-- CVAR_UPDATE fires synchronously for every cvar write, with the name and the
-- new value, so a change is seen the instant it happens and nothing runs in
-- between. Writing the value back fires the event once more with the locked
-- value, which matches and stops there.
--
-- ── Restart-only cvars ───────────────────────────────────────────────────────
--
-- overrideArchive is read when the client starts and loads its data, so a
-- write takes effect at the NEXT launch. The lock still matters -- it is what
-- makes the next launch right -- but a correction can't fix the session it
-- happens in. So the value the session started with is remembered, and when it
-- was wrong the panel and chat say a restart is needed rather than claiming
-- the setting is "on".

local AniMods = _G.AniMods

local CVarLock = {
    title = "CVar Lock",
    description = "Keeps chosen console variables at your value, including 反和谐.",
    dbKey = "cvarLock",
    category = "Automation",
}

-- value is a string: C_CVar.GetCVar answers in strings, and comparing two
-- strings avoids "0" vs 0 never being equal.
local LOCKS = {
    {
        cvar    = "overrideArchive",
        value   = "0",
        label   = "反和谐 (overrideArchive = 0)",
        restart = true,
        help    = "Loads the normal game data instead of the CN client's "
               .. "alternate set (bones, blood and corpses as designed). Read "
               .. "when the game starts, so a change applies after a full "
               .. "restart -- /reload is not enough.",
    },
}

local moduleEnabled = true
local watcher
local pendingCombat     -- a correction combat is holding up
local loadedWith = {}   -- cvar -> value when this session started
local corrected  = {}   -- cvar -> times written back this session

local function ModuleDB()
    AniModsDB.cvarLock = AniModsDB.cvarLock or {}
    return AniModsDB.cvarLock
end

-- Per lock, default on: the list is short and every entry is there because
-- it was wanted.
local function LockOn(lock)
    local v = ModuleDB()[lock.cvar]
    if v == nil then return true end
    return v
end

local function LockFor(cvar)
    for _, lock in ipairs(LOCKS) do
        -- Case-insensitive without allocating, as in SoundSwitch: the event's
        -- casing is not worth relying on.
        if _G.strcmputf8i(cvar, lock.cvar) == 0 then return lock end
    end
    return nil
end

-- nil from GetCVar means the client has no such cvar at all, which is a
-- genuine runtime answer rather than an API that might be misspelled: a lock
-- for something this client doesn't have just stands still.
local function Hold(lock)
    if not (moduleEnabled and LockOn(lock)) then return end
    local current = _G.C_CVar.GetCVar(lock.cvar)
    if current == nil or current == lock.value then return end

    -- Some cvars refuse writes in combat. Rather than learn which, every
    -- correction waits for combat to end -- nothing here is urgent to the
    -- second, and a restart-only cvar can't change the fight anyway.
    if _G.InCombatLockdown() then
        pendingCombat = true
        return
    end

    _G.C_CVar.SetCVar(lock.cvar, lock.value)
    corrected[lock.cvar] = (corrected[lock.cvar] or 0) + 1
    if lock.restart then
        AniMods.Print(("%s was %s, set back to %s. Restart the game to apply it.")
            :format(lock.cvar, current, lock.value))
    end
end

local function HoldAll()
    for _, lock in ipairs(LOCKS) do Hold(lock) end
end

-- ---------------------------------------------------------------------------
-- Status panel
-- ---------------------------------------------------------------------------

function CVarLock:GetInfoRows()
    local rows = {}

    rows[#rows + 1] = { section = "Locks" }
    for _, lock in ipairs(LOCKS) do
        local current = _G.C_CVar.GetCVar(lock.cvar)
        rows[#rows + 1] = {
            label = lock.label,
            get   = function() return LockOn(lock) end,
            set   = function(v)
                ModuleDB()[lock.cvar] = v and true or false
                if v then Hold(lock) end
            end,
            note  = current == nil and "Not on this client" or nil,
            help  = lock.help,
        }
    end

    rows[#rows + 1] = { section = "Right now" }
    for _, lock in ipairs(LOCKS) do
        local current = _G.C_CVar.GetCVar(lock.cvar)
        if current ~= nil then
            rows[#rows + 1] = {
                label = lock.cvar,
                value = current,
                help  = "The value the client holds this moment, locked to "
                     .. lock.value .. ".",
            }
            if lock.restart then
                local started = loadedWith[lock.cvar]
                rows[#rows + 1] = {
                    label = "In effect this session",
                    state = started == lock.value,
                    help  = "This session started with " .. tostring(started)
                         .. ". The client reads it only at startup, so a "
                         .. "corrected value applies after a full restart.",
                }
            end
            rows[#rows + 1] = {
                label = "Written back this session",
                value = tostring(corrected[lock.cvar] or 0),
            }
        end
    end

    return rows
end

-- ---------------------------------------------------------------------------
-- Lifecycle
-- ---------------------------------------------------------------------------

function CVarLock:Enable()
    -- Before anything is written: this is what the running session loaded.
    for _, lock in ipairs(LOCKS) do
        loadedWith[lock.cvar] = _G.C_CVar.GetCVar(lock.cvar)
    end

    watcher = _G.CreateFrame("Frame")
    watcher:RegisterEvent("CVAR_UPDATE")
    watcher:RegisterEvent("PLAYER_REGEN_ENABLED")
    watcher:SetScript("OnEvent", function(_, event, cvar)
        if event == "PLAYER_REGEN_ENABLED" then
            if pendingCombat then
                pendingCombat = false
                HoldAll()
            end
            return
        end
        -- Fires for every cvar in the game, so the first job is to drop the
        -- ones that aren't locked, cheaply.
        local lock = cvar and LockFor(cvar)
        if lock then
            Hold(lock)
            if AniMods.RefreshUI then AniMods.RefreshUI() end
        end
    end)

    -- Deferred like DamageMeter: an addon that writes these during its own
    -- startup would otherwise land after us -- though CVAR_UPDATE would catch
    -- that anyway, this keeps the login correction to one write.
    AniMods.W.OnReady(HoldAll)
end

-- Live: switching off just stops holding. The value is left where it is --
-- unlocking is not a request to change anything.
function CVarLock:SetEnabled(on)
    moduleEnabled = on and true or false
    if moduleEnabled then HoldAll() end
    return true
end

AniMods.RegisterModule("CVarLock", CVarLock)
