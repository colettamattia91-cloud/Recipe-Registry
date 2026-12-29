local Addon = _G.RecipeRegistry

-- Gli avvisi degli ordini chiesti con Ask (Orders/OrderAsk.lua).
--
-- Una busta la si trova aprendo la cassetta; una richiesta fatta con un
-- sussurro dell'addon non lascia niente da trovare, e senza un avviso
-- l'artigiano non se ne accorgerebbe mai (l'utente, 28/12). Quindi, a chi
-- crafta: una finestrella con Accept e Decline, un suono e una riga in chat.
-- Una alla volta; in combattimento la finestrella e il suono aspettano la
-- fine. Later, la X o Esc la mettono via: la richiesta resta in For others, nel
-- numero sul bottone della Craft list, e torna al login dopo.
--
-- A chi ha chiesto: la risposta in chat, con un suono.
local OrderAlert = Addon:NewModule("OrderAlert", "AceEvent-3.0", "AceTimer-3.0")
Addon.OrderAlert = OrderAlert

local Style = Addon.Style

local WIDTH = 380
local MAX_LINES = 8
-- Comparsa sotto il mouse mentre si clicca altro, non deve rispondere da sola.
local SETTLE_SECONDS = 0.8
-- Quanto ci mette il roster chiesto a tornare (Core lo raccoglie per 3 secondi).
local PLACE_SECONDS = 6
-- Dopo il login, quando la chat ha finito: come il promemoria di OrdersFrame.
local LOGIN_DELAY = 8

local function ask() return Addon.OrderAsk end

local function popupEnabled()
    local profile = Addon.db and Addon.db.profile
    return not (profile and profile.orders and profile.orders.askPopup == false)
end

local function inCombat()
    return _G.InCombatLockdown ~= nil and _G.InCombatLockdown() == true
end

local function playSound(name, fallback)
    if type(_G.PlaySound) ~= "function" then return end
    pcall(_G.PlaySound, _G.SOUNDKIT and _G.SOUNDKIT[name] or fallback)
end

local function itemsText(items)
    local parts = {}
    for itemID, count in pairs(items or {}) do
        local name = Addon.ShoppingList and Addon.ShoppingList.ItemName(itemID) or ("item " .. tostring(itemID))
        parts[#parts + 1] = string.format("%d %s", count, name)
    end
    table.sort(parts)
    return table.concat(parts, ", ")
end

local function suppliesText(set)
    local parts = {}
    for itemID in pairs(set or {}) do
        parts[#parts + 1] = Addon.ShoppingList and Addon.ShoppingList.ItemName(itemID) or ("item " .. tostring(itemID))
    end
    table.sort(parts)
    return table.concat(parts, ", ")
end

local function crafts(order)
    local total = 0
    for _, line in ipairs(order.lines) do
        if not line.part then total = total + line.qty end
    end
    return total
end

-- "2x Enchant Weapon - Crusader" oppure "4 crafts": in chat basta questo.
local function shortText(order)
    if #order.lines == 1 then return Addon.OrdersFrame.LinesText(order) end
    return string.format("%d crafts", crafts(order))
end

-- La riga di chat di ogni cosa che succede, o nil.
function OrderAlert.ChatText(what, order)
    if what == "new" then
        return string.format("%s asks you for %s. Accept or decline it: %s.", Style.MemberName(order.requester),
            shortText(order), Addon.ChatLink.Text("others"))
    elseif what == "withdrawn" then
        local text = string.format("%s took back the request for %s.", Style.MemberName(order.requester), shortText(order))
        if next(order.arrived or {}) then text = text .. " You still have " .. itemsText(order.arrived) .. " of theirs." end
        return text
    elseif what == "gave" then
        return string.format("%s gave you part of the materials for %s. The rest comes in the next trade.",
            Style.MemberName(order.requester), shortText(order))
    elseif what == "given" then
        return string.format("%s gave you the materials for %s. Craft it: %s.",
            Style.MemberName(order.requester), shortText(order), Addon.ChatLink.Text("others"))
    elseif what == "accepted" then
        return string.format("%s accepted: %s.%s", Style.MemberName(order.crafter), shortText(order),
            next(order.materials or {}) and (" Bring the materials: " .. Addon.ChatLink.Text("mine") .. ".")
                or " They have the materials.")
    elseif what == "declined" then
        return string.format("%s can't do %s.", Style.MemberName(order.crafter), shortText(order))
    elseif what == "mailed" then
        return string.format("%s finished %s: it's on its way by mail%s.", Style.MemberName(order.crafter),
            shortText(order), order.recipient and (" to " .. Style.MemberName(order.recipient)) or "")
    elseif what == "done" then
        return string.format("%s finished %s: the order is closed.", Style.MemberName(order.crafter), shortText(order))
    end
    return nil
end

-- Il testo della finestrella.
function OrderAlert.PopupText(order)
    local place = Style.MemberPlace(order.requester)
    local lines = { Style.MemberName(order.requester) .. (place and (", " .. place .. ",") or "") .. " asks you for:" }
    local shown, hidden = 0, 0
    for _, line in ipairs(order.lines) do
        if shown < MAX_LINES then
            shown = shown + 1
            lines[#lines + 1] = "   " .. Style.ColorText(Addon.OrdersFrame.LinesText({ lines = { line } }), { 1, 1, 1 })
        else
            hidden = hidden + 1
        end
    end
    if hidden > 0 then lines[#lines + 1] = string.format("   and %d more", hidden) end
    if next(order.bring or {}) then
        lines[#lines + 1] = " "
        lines[#lines + 1] = "They bring: " .. Style.ColorText(itemsText(order.bring), { 1, 1, 1 })
    end
    if next(order.crafterSupplies or {}) then
        if not next(order.bring or {}) then lines[#lines + 1] = " " end
        lines[#lines + 1] = "You provide: " .. Style.ColorText(suppliesText(order.crafterSupplies), { 1, 1, 1 })
    end
    return table.concat(lines, "\n")
end

-- ---------------------------------------------------------------- la finestrella

function OrderAlert:CreateFrame()
    if self.frame then return self.frame end
    local f = CreateFrame("Frame", "RecipeRegistryAskPopup", UIParent, "BackdropTemplate")
    self.frame = f
    f:SetSize(WIDTH, 120)
    f:SetPoint("TOP", UIParent, "TOP", 0, -160)
    f:SetFrameStrata("DIALOG")
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    f:SetMovable(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    Style.Backdrop(f, Style.COLOR_BG, { 1, 0.82, 0, 0.8 })
    f:Hide()

    f.title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    f.title:SetPoint("TOPLEFT", 14, -12)
    f.title:SetText("Craft request")
    f.count = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    f.count:SetPoint("TOPRIGHT", -14, -14)
    f.text = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    f.text:SetPoint("TOPLEFT", 14, -34)
    f.text:SetWidth(WIDTH - 28)
    f.text:SetJustifyH("LEFT")
    f.text:SetTextColor(0.85, 0.85, 0.85)

    f.accept = Style.CreateButton(f, "Accept", 100, 24)
    f.accept:SetPoint("BOTTOMLEFT", 14, 12)
    f.accept:SetScript("OnClick", function() OrderAlert:Answer(true) end)
    f.decline = Style.CreateButton(f, "Decline", 100, 24)
    f.decline:SetPoint("LEFT", f.accept, "RIGHT", 10, 0)
    f.decline:SetScript("OnClick", function() OrderAlert:Answer(false) end)
    f.later = Style.CreateButton(f, "Later", 70, 24)
    f.later:SetPoint("BOTTOMRIGHT", -14, 12)
    f.later:SetScript("OnClick", function() f:Hide() end)
    Style.Tooltip(f.later, "Later", "The request waits in For others: open it with /rr orders.")

    -- Chiusa senza rispondere (Later, Esc): non torna fino al prossimo login.
    -- Quella dopo, se c'e', prende il posto.
    f:SetScript("OnHide", function()
        -- Nascosta tutta l'interfaccia (Alt-Z, un filmato): non l'ha chiusa nessuno.
        if f:IsShown() then return end
        local order = self.current
        self.current = nil
        if order then
            self.later = self.later or {}
            self.later[order.key] = true
            self:ScheduleTimer("Refresh", 0.1)
        end
    end)
    if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, "RecipeRegistryAskPopup") end
    return f
end

-- Quella da mostrare: la piu' vecchia senza risposta e non messa via.
function OrderAlert:Next()
    local first, count = nil, 0
    for _, order in ipairs(ask():Waiting()) do
        if not (self.later and self.later[order.key]) then
            first = first or order
            count = count + 1
        end
    end
    return first, count
end

function OrderAlert:Refresh()
    local order, count = self:Next()
    if not order or not popupEnabled() then
        if self.frame and self.frame:IsShown() then
            self.current = nil
            self.frame:Hide()
        end
        return
    end
    -- Gia' a schermo: resta lei, anche se ne arriva un'altra.
    local shown = self.frame and self.frame:IsShown() and self.current
    if shown and shown.status == "asked" then order = shown end
    if not shown and inCombat() then
        self.waitingForCombat = true
        return
    end
    local f = self:CreateFrame()
    f.text:SetText(OrderAlert.PopupText(order))
    f.count:SetText(count > 1 and string.format("%d waiting", count) or "")
    f:SetHeight(34 + math.ceil(f.text:GetStringHeight() or 40) + 50)
    if shown == order then return end
    self.current = order
    f.accept:Disable()
    f.decline:Disable()
    if self.settleTimer then self:CancelTimer(self.settleTimer, true) end
    self.settleTimer = self:ScheduleTimer(function()
        self.settleTimer = nil
        f.accept:Enable()
        f.decline:Enable()
    end, SETTLE_SECONDS)
    f:Show()
    playSound("IG_PLAYER_INVITE", 880)
    -- La zona di chi chiede puo' essere vecchia: si chiede, e si riscrive il testo.
    if Addon.OrdersFrame.FreshenZones() then self:ScheduleTimer("Refresh", PLACE_SECONDS) end
end

function OrderAlert:Answer(accept)
    local order = self.current
    if not order then return end
    -- Prima si mette via, cosi' OnHide non la conta fra quelle rimandate.
    self.current = nil
    self.frame:Hide()
    if ask():Answer(order.key, accept) and accept then
        Addon:Print(string.format("Accepted %s for %s. Once you have the materials, craft it: %s.",
            shortText(order), Style.MemberName(order.requester), Addon.ChatLink.Text("others")))
        if Addon.Tutorial then Addon.Tutorial:OnAccepted() end
    end
    self:Refresh()
end

-- ---------------------------------------------------------------- cosa succede

function OrderAlert:OnAsk(_, what, order)
    if type(order) ~= "table" then return end
    local text = OrderAlert.ChatText(what, order)
    if text then Addon:Print(text) end
    if what == "accepted" or what == "declined" then playSound("MAP_PING", 3175) end
    if what == "new" and not popupEnabled() and not inCombat() then playSound("IG_PLAYER_INVITE", 880) end
    self:Refresh()
end

-- Risposto da For others, o ritirata: la finestrella non resta indietro.
function OrderAlert:OnOrdersChanged()
    if self.current and self.current.status ~= "asked" then
        self.current = nil
        self.frame:Hide()
        self:Refresh()
    end
end

function OrderAlert:OnCombatEnd()
    if not self.waitingForCombat then return end
    self.waitingForCombat = nil
    self:Refresh()
end

function OrderAlert:OnEnteringWorld(_, isInitialLogin, isReloadingUi)
    if isInitialLogin or isReloadingUi then self:ScheduleTimer("Refresh", LOGIN_DELAY) end
end

function OrderAlert:OnEnable()
    self:RegisterMessage(ask().EVENT_MESSAGE, "OnAsk")
    self:RegisterMessage(Addon.OrderStore.CHANGED_MESSAGE, "OnOrdersChanged")
    self:RegisterEvent("PLAYER_REGEN_ENABLED", "OnCombatEnd")
    self:RegisterEvent("PLAYER_ENTERING_WORLD", "OnEnteringWorld")
end
