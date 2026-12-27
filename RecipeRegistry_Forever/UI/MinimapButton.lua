local Addon = _G.RecipeRegistry
local MinimapButton = Addon:NewModule("MinimapButton", "AceEvent-3.0")
Addon.MinimapButton = MinimapButton

local ICON_TEXTURE = "Interface\\Icons\\INV_Misc_Book_11"
local LDB = LibStub("LibDataBroker-1.1")
local DBIcon = LibStub("LibDBIcon-1.0")
local OBJECT_NAME = "RecipeRegistry"

local function getSettings()
    if not Addon.db or not Addon.db.profile then return nil end
    local settings = Addon.db.profile.minimap
    if type(settings) ~= "table" then
        Addon.db.profile.minimap = { hide = false, minimapPos = 220 }
        settings = Addon.db.profile.minimap
    end
    if settings.hide == nil then settings.hide = false end
    if type(settings.minimapPos) ~= "number" then
        local legacyAngle = settings.angle
        if type(legacyAngle) == "number" then
            if math.abs(legacyAngle) <= (math.pi * 2 + 0.001) then
                settings.minimapPos = math.deg(legacyAngle) % 360
            else
                settings.minimapPos = legacyAngle % 360
            end
        else
            settings.minimapPos = 220
        end
    end
    return settings
end

-- Right-click opens the options, as it does on most minimap buttons: that is
-- where players look for them. The sync status it used to print is a
-- diagnostic, and it stays one modifier away and on /rr sync.
--
-- Shift-left-click opens the craft list, the window a player reaches for
-- standing at the auction house or the bank, without the registry in the way.
-- Shift and not the middle button: not every mouse has one, and the right
-- side already uses Shift the same way.
local function handleClick(_, button)
    local shift = IsShiftKeyDown and IsShiftKeyDown()
    if button == "LeftButton" then
        if shift and Addon.ShoppingListFrame then
            Addon.ShoppingListFrame:Toggle()
        elseif Addon.UI then
            Addon.UI:Toggle()
        end
    elseif shift then
        if Addon.Sync then Addon.Sync:DumpStatus() end
    elseif Addon.Options and Addon.Options.Open then
        Addon.Options:Open()
    end
end

local function showTooltip(tooltip)
    tooltip:AddLine("Recipe Registry")
    -- Gli ordini ricevuti ancora da seguire (OrderStore:PendingWork).
    local work = Addon.OrderStore and Addon.OrderStore.PendingWork and Addon.OrderStore:PendingWork()
    local lines = work and Addon.OrdersFrame and Addon.OrdersFrame.ReminderLines(work)
    for _, line in ipairs(lines or {}) do tooltip:AddLine(line, 1, 0.82, 0, true) end
    tooltip:AddLine("|cffffffffLeft-click|r to toggle window", 0.8, 0.8, 0.8)
    tooltip:AddLine("|cffffffffShift-left-click|r to toggle the craft list", 0.8, 0.8, 0.8)
    tooltip:AddLine("|cffffffffRight-click|r for options", 0.8, 0.8, 0.8)
    tooltip:AddLine("|cffffffffShift-right-click|r to show sync status", 0.8, 0.8, 0.8)
    tooltip:AddLine("|cffffffffDrag|r to reposition", 0.8, 0.8, 0.8)
end

function MinimapButton:OnEnable()
    if not self.ldbObject then
        self.ldbObject = LDB:NewDataObject(OBJECT_NAME, {
            type = "launcher",
            text = "Recipe Registry",
            icon = ICON_TEXTURE,
            OnClick = handleClick,
            OnTooltipShow = showTooltip,
        })
    end

    local settings = getSettings()
    if not DBIcon:IsRegistered(OBJECT_NAME) then
        DBIcon:Register(OBJECT_NAME, self.ldbObject, settings)
    end
    self.button = DBIcon:GetMinimapButton(OBJECT_NAME)
    self:Refresh()
end

function MinimapButton:Refresh()
    local settings = getSettings()
    if not settings then return end
    if DBIcon:IsRegistered(OBJECT_NAME) then
        DBIcon:Refresh(OBJECT_NAME, settings)
    end
end

function MinimapButton:ToggleHidden()
    local settings = getSettings()
    if not settings then return end
    settings.hide = not settings.hide
    if DBIcon:IsRegistered(OBJECT_NAME) then
        if settings.hide then
            DBIcon:Hide(OBJECT_NAME)
        else
            DBIcon:Show(OBJECT_NAME)
            DBIcon:Refresh(OBJECT_NAME, settings)
        end
    end
    Addon:Print("Minimap button " .. (settings.hide and "hidden" or "shown"))
end
