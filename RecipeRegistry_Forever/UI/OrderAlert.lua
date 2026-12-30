local Addon = _G.RecipeRegistry

-- Gli avvisi degli ordini chiesti con Ask (Orders/OrderAsk.lua).
--
-- Una busta la si trova aprendo la cassetta; una richiesta fatta con un
-- sussurro dell'addon non lascia niente da trovare, e senza un avviso
-- l'artigiano non se ne accorgerebbe mai (l'utente, 28/12). Quindi, a chi
-- crafta: una finestrella con Accept e Decline, un suono e una riga in chat.
-- Una alla volta. In combattimento, in un dungeon, in un campo di battaglia o in
-- un raid c'e' solo la riga in chat: finestrella e suono aspettano che si esca
-- (l'utente, 30/12).
--
-- Una finestrella per persona, con tutto quello che ha chiesto e una risposta
-- sola. Dopo mezzo minuto, o con Later o Esc, si riduce a un'etichetta con il
-- numero delle richieste: sta li' finche' non si risponde, e un clic la riapre.
-- Cosi' non copre lo schermo e non ci si dimentica di nessuno (l'utente, 30/12).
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
-- Il nome di un oggetto mai visto arriva dal server poco dopo averlo chiesto: si
-- aspetta quello, senno' si legge "5 item 2592". Se non arriva si va avanti.
local NAME_SECONDS, NAME_TRIES = 0.25, 12
-- Dove un avviso a schermo da' fastidio (IsInInstance).
-- Quanto resta a schermo senza che nessuno la tocchi.
local SHOW_SECONDS, HOVER_SECONDS = 30, 5
local QUIET_PLACES = { party = true, raid = true, pvp = true, arena = true, scenario = true }

local function ask() return Addon.OrderAsk end

local function popupEnabled()
    local profile = Addon.db and Addon.db.profile
    return not (profile and profile.orders and profile.orders.askPopup == false)
end

local function inCombat()
    return _G.InCombatLockdown ~= nil and _G.InCombatLockdown() == true
end

local function inQuietPlace()
    if type(_G.IsInRaid) == "function" and _G.IsInRaid() then return true end
    if type(_G.IsInInstance) ~= "function" then return false end
    local inside, kind = _G.IsInInstance()
    return inside and QUIET_PLACES[kind] == true or false
end

local function busy() return inCombat() or inQuietPlace() end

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

-- true se un testo di quest'ordine nominerebbe un oggetto di cui il client non sa
-- ancora il nome. Intanto lo chiede.
local function unnamed(order)
    local list = Addon.ShoppingList
    if not list then return false end
    local missing = false
    local function look(itemID)
        if type(itemID) ~= "number" or itemID <= 0 or list.ItemName(itemID) then return end
        list.RequestItemData(itemID)
        missing = true
    end
    for _, line in ipairs(order.lines or {}) do look(line.recipeKey) end
    for _, field in ipairs({ "bring", "arrived", "crafterSupplies" }) do
        for itemID in pairs(order[field] or {}) do look(itemID) end
    end
    return missing
end

-- Le richieste di una persona come se fossero una: le righe uguali si sommano.
local function merge(orders)
    if #orders == 1 then return orders[1] end
    local all = { requester = orders[1].requester, lines = {}, bring = {}, crafterSupplies = {} }
    local lineOf = {}
    for _, order in ipairs(orders) do
        for _, line in ipairs(order.lines) do
            local id = tostring(line.recipeKey) .. (line.part and ":part" or "")
            if lineOf[id] then
                lineOf[id].qty = lineOf[id].qty + line.qty
            else
                lineOf[id] = { recipeKey = line.recipeKey, qty = line.qty, part = line.part }
                all.lines[#all.lines + 1] = lineOf[id]
            end
        end
        for itemID, count in pairs(order.bring or {}) do all.bring[itemID] = (all.bring[itemID] or 0) + count end
        for itemID in pairs(order.crafterSupplies or {}) do all.crafterSupplies[itemID] = true end
    end
    return all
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
    Style.Tooltip(f.later, "Later", "Shrinks to a small label: click it to come back here. The request waits in For others too.")

    -- Chiusa senza rispondere (Later, Esc, o da sola): resta l'etichetta. Quella
    -- di un altro, se c'e', prende il posto.
    f:SetScript("OnHide", function()
        -- Nascosta tutta l'interfaccia (Alt-Z, un filmato): non l'ha chiusa nessuno.
        if f:IsShown() then return end
        local orders = self.current
        self.current = nil
        if orders then
            self.later = self.later or {}
            for _, order in ipairs(orders) do self.later[order.key] = true end
            self:ScheduleTimer("Refresh", 0.1)
        end
    end)
    if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, "RecipeRegistryAskPopup") end
    return f
end

-- L'etichetta, dove stava la finestrella. Il destro la toglie fino alla prossima
-- richiesta, o al login.
function OrderAlert:CreateTag()
    if self.tag then return self.tag end
    local tag = Style.CreateButton(UIParent, "", 150, 24)
    self.tag = tag
    tag:SetPoint("TOP", self:CreateFrame(), "TOP", 0, 0)
    tag:SetFrameStrata("MEDIUM")
    if tag.SetBackdropBorderColor then tag:SetBackdropBorderColor(1, 0.82, 0, 0.8) end
    tag:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    tag:SetScript("OnClick", function(_, button)
        if button == "RightButton" then
            self.tagHidden = true
        else
            self.later = nil
        end
        self:Refresh()
    end)
    Style.Tooltip(tag, "Craft requests",
        "Guildmates are waiting for your answer. Click to see what they ask. Right-click hides this until the next request.")
    tag:Hide()
    return tag
end

function OrderAlert:ShowTag(count)
    if count == 0 or self.tagHidden then
        if self.tag then self.tag:Hide() end
        return
    end
    local tag = self:CreateTag()
    tag:SetText(Style.ColorText(count == 1 and "1 craft request" or string.format("%d craft requests", count), Style.GOLD))
    tag:Show()
end

-- Cosa mostrare: le richieste di una persona, la piu' vecchia per prima, e
-- quante persone aspettano. Chi e' gia' a schermo ci resta. Le messe via no: il
-- terzo valore e' quante sono.
function OrderAlert:Next()
    local by, people, away, first = {}, 0, 0, nil
    for _, order in ipairs(ask():Waiting()) do
        if self.later and self.later[order.key] then
            away = away + 1
        else
            if not by[order.requester] then
                by[order.requester] = {}
                people = people + 1
                first = first or order.requester
            end
            table.insert(by[order.requester], order)
        end
    end
    local shown = self.current and self.current[1].requester
    return by[shown or false] or by[first or false], people, away
end

-- Di queste, quelle di cui si sanno gia' i nomi; per le altre li si aspetta.
-- named: nil mai guardato, false si aspetta, true pronta.
function OrderAlert:Named(orders)
    self.named = self.named or {}
    local out = {}
    for _, order in ipairs(orders) do
        local key = order.key
        if self.named[key] == nil then
            self.named[key] = not unnamed(order)
            if not self.named[key] then
                self:ScheduleTimer(function()
                    self:WhenNamed(order, function()
                        self.named[key] = true
                        self:Refresh()
                    end, 1)
                end, NAME_SECONDS)
            end
        end
        if self.named[key] then out[#out + 1] = order end
    end
    return out
end

-- run quando i nomi ci sono tutti, o dopo aver aspettato abbastanza.
function OrderAlert:WhenNamed(order, run, tries)
    tries = tries or 0
    if tries >= NAME_TRIES or not unnamed(order) then return run() end
    self:ScheduleTimer(function() self:WhenNamed(order, run, tries + 1) end, NAME_SECONDS)
end

function OrderAlert:StopTimer(name)
    if self[name] then self:CancelTimer(self[name], true) end
    self[name] = nil
end

-- Nessuno risponde: si riduce all'etichetta. Col mouse sopra la si sta leggendo.
function OrderAlert:Expire()
    self.expireTimer = nil
    local f = self.frame
    if not (f and f:IsShown()) then return end
    if f:IsMouseOver() then
        self.expireTimer = self:ScheduleTimer("Expire", HOVER_SECONDS)
        return
    end
    f:Hide()
end

function OrderAlert:Refresh()
    local orders, people, away = self:Next()
    if not popupEnabled() then orders, away = nil, 0 end
    -- Dove da' fastidio aspetta, anche se era gia' a schermo: non conta come
    -- messa via, e torna da sola (OnPlaceChanged). L'etichetta in combattimento
    -- resta, senno' andrebbe e verrebbe a ogni scontro.
    self.waiting = (orders ~= nil or away > 0) and busy()
    orders = not self.waiting and orders and self:Named(orders) or {}
    if #orders == 0 then
        if self.frame and self.frame:IsShown() then
            self.current = nil
            self.frame:Hide()
        end
        return self:ShowTag(inQuietPlace() and 0 or away)
    end
    self:ShowTag(0)
    local shown = self.frame and self.frame:IsShown() and self.current
    if shown and shown[1].requester ~= orders[1].requester then shown = nil end
    local same = shown and #shown == #orders
    for i, order in ipairs(orders) do same = same and shown[i] == order end
    local f = self:CreateFrame()
    f.text:SetText(OrderAlert.PopupText(merge(orders)))
    f.count:SetText(people > 1 and string.format("%d waiting", people) or "")
    f:SetHeight(34 + math.ceil(f.text:GetStringHeight() or 40) + 50)
    if same then return end
    -- Nuova, o con una richiesta in piu': si riparte, anche con la pausa prima
    -- dei clic, perche' Accept risponde a tutto quello che c'e' scritto.
    self.current = orders
    self:StopTimer("expireTimer")
    self.expireTimer = self:ScheduleTimer("Expire", SHOW_SECONDS)
    f.accept:Disable()
    f.decline:Disable()
    if self.settleTimer then self:CancelTimer(self.settleTimer, true) end
    self.settleTimer = self:ScheduleTimer(function()
        self.settleTimer = nil
        f.accept:Enable()
        f.decline:Enable()
    end, SETTLE_SECONDS)
    f:Show()
    -- Una volta per richiesta: dopo ogni combattimento la finestrella torna, il
    -- suono no.
    self.heard = self.heard or {}
    local new = false
    for _, order in ipairs(orders) do
        new = new or not self.heard[order.key]
        self.heard[order.key] = true
    end
    if new and not shown then playSound("IG_PLAYER_INVITE", 880) end
    -- La zona di chi chiede puo' essere vecchia: si chiede, e si riscrive il testo.
    if Addon.OrdersFrame.FreshenZones() then self:ScheduleTimer("Refresh", PLACE_SECONDS) end
end

function OrderAlert:Answer(accept)
    local orders = self.current
    if not orders then return end
    -- Prima si mette via, cosi' OnHide non la conta fra quelle rimandate.
    self.current = nil
    self.frame:Hide()
    local answered = {}
    for _, order in ipairs(orders) do
        if ask():Answer(order.key, accept) then answered[#answered + 1] = order end
    end
    if accept and #answered > 0 then
        Addon:Print(string.format("Accepted %s for %s. Once you have the materials, craft it: %s.",
            shortText(merge(answered)), Style.MemberName(answered[1].requester), Addon.ChatLink.Text("others")))
        if Addon.Tutorial then Addon.Tutorial:OnAccepted() end
    end
    self:Refresh()
end

-- ---------------------------------------------------------------- cosa succede

function OrderAlert:OnAsk(_, what, order)
    if type(order) ~= "table" then return end
    self:WhenNamed(order, function()
        local text = OrderAlert.ChatText(what, order)
        if text then Addon:Print(text) end
        if what == "accepted" or what == "declined" then playSound("MAP_PING", 3175) end
        if what == "new" then
            self.tagHidden = nil
            if not popupEnabled() and not busy() then playSound("IG_PLAYER_INVITE", 880) end
        end
        self:Refresh()
    end)
end

-- Risposto da For others, o ritirata: finestrella ed etichetta non restano
-- indietro.
function OrderAlert:OnOrdersChanged()
    if self.current or (self.tag and self.tag:IsShown()) then self:Refresh() end
end

-- Combattimento, gruppo o posto cambiati: quella che aspettava si apre, quella
-- aperta si toglie.
function OrderAlert:OnPlaceChanged()
    local shown = self.frame and self.frame:IsShown()
    shown = shown or (self.tag and self.tag:IsShown())
    if (self.waiting and not busy()) or (shown and busy()) then self:Refresh() end
end

function OrderAlert:OnEnteringWorld(_, isInitialLogin, isReloadingUi)
    if isInitialLogin or isReloadingUi then return self:ScheduleTimer("Refresh", LOGIN_DELAY) end
    self:OnPlaceChanged()
end

function OrderAlert:OnEnable()
    self:RegisterMessage(ask().EVENT_MESSAGE, "OnAsk")
    self:RegisterMessage(Addon.OrderStore.CHANGED_MESSAGE, "OnOrdersChanged")
    self:RegisterEvent("PLAYER_REGEN_DISABLED", "OnPlaceChanged")
    self:RegisterEvent("PLAYER_REGEN_ENABLED", "OnPlaceChanged")
    self:RegisterEvent("GROUP_ROSTER_UPDATE", "OnPlaceChanged")
    self:RegisterEvent("PLAYER_ENTERING_WORLD", "OnEnteringWorld")
end
