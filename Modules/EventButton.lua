-- EventButton
-- Hides the minimap's external event button (活动 on the zhCN client).
--
-- MinimapBackdrop.ExternalEventURLButton, Blizzard_Minimap's
-- Shared\ExternalEventURLMinimapButton: a round button with a glow that opens
-- a web page for an event running outside the game. Its tooltip is the global
-- GAMEMENU_EXTERNALEVENT. Blizzard shows it whenever C_ExternalEventURL says
-- there is a URL to show, so it sits on the ring for as long as the event runs,
-- whether you've already looked at it or not.
--
-- Blizzard decides visibility in the button's own Refresh(), which runs on
-- EXTERNAL_EVENT_URL_CHANGED and from its OnShow. So the hold is a HookScript
-- on OnShow: Blizzard's handler runs first (its SetShown(true) is a no-op on a
-- shown frame), then this hides it again. No polling, and nothing of
-- Blizzard's is replaced. Switching the module off hands the decision back by
-- calling that same Refresh().
--
-- No conditions. EllesmereUIMinimap repositions the button
-- (EBS._ApplyExternalEventButton) but never shows or hides it, so the two
-- don't overlap. The frame is plain and unprotected, so combat doesn't matter.

local AniMods = _G.AniMods

local EventButton = {
    title = "Hide Event Button",
    description = "Hides the minimap's external event (活动) button.",
    category = "Additions",
}

local moduleEnabled = true
local hooked = false

-- A lookup that can genuinely come back empty: a minimap replacement may have
-- done away with MinimapBackdrop.
--
-- The annotations (ketho.wow-api 0.22.3, 12.0.1) predate this button. Both
-- names are verified in wow-ui-source's live and forever branches:
-- Mainline\Minimap.xml parentKey="ExternalEventURLButton", and
-- GAMEMENU_EXTERNALEVENT in the button's own OnEnter.
local function Button()
    local backdrop = _G.MinimapBackdrop
    ---@diagnostic disable-next-line: undefined-field
    return backdrop and backdrop.ExternalEventURLButton
end

local function Apply()
    local button = Button()
    if not button then return end
    if not hooked then
        hooked = true
        button:HookScript("OnShow", function(self)
            if moduleEnabled then self:Hide() end
        end)
    end
    if moduleEnabled then
        button:Hide()
    else
        button:Refresh()
    end
end

-- ---------------------------------------------------------------------------
-- Status panel
-- ---------------------------------------------------------------------------

function EventButton:GetInfoRows()
    local button = Button()
    return {
        {
            label = "Button found",
            state = button ~= nil,
            help  = "MinimapBackdrop.ExternalEventURLButton. Missing only if "
                 .. "another addon has replaced the minimap backdrop.",
        },
        {
            label = "Its tooltip",
            ---@diagnostic disable-next-line: undefined-field
            value = _G.GAMEMENU_EXTERNALEVENT,
            help  = "What the button says when you hover it, in your client's "
                 .. "language, so you can check that this is the button you meant.",
        },
        {
            label = "Event running",
            state = _G.C_ExternalEventURL.CanShow() and _G.C_ExternalEventURL.HasURL() or false,
            help  = "Whether Blizzard would show the button right now. It "
                 .. "only appears while an event has a page to open.",
        },
    }
end

-- ---------------------------------------------------------------------------
-- Lifecycle
-- ---------------------------------------------------------------------------

function EventButton:Enable()
    moduleEnabled = true
    AniMods.W.OnReady(Apply)
end

-- Live: off hands the button back to Blizzard's Refresh, which shows it again
-- if an event is running.
function EventButton:SetEnabled(on)
    moduleEnabled = on and true or false
    Apply()
    return true
end

AniMods.RegisterModule("EventButton", EventButton)
