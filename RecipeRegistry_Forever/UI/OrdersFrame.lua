local Addon = _G.RecipeRegistry

-- Gli ordini: la scheda "For others" della finestra della lista
-- (UI/ShoppingListFrame.lua), con gli ordini che mi sono arrivati per posta, e
-- lo stato e le azioni degli ordini che ho chiesto io, che stanno fra le righe
-- di "My list". Ogni riga ha lo stato scritto come frase, le azioni che quello
-- stato permette e, finche' c'e' da craftare, il suo bottone Craft.
--
-- Fino al 23/12 era una finestra a se', "Craft orders", con le schede Sent e
-- Received, e prima ancora c'era una terza finestrella alla cassetta: lista,
-- dialogo e ordini erano tre posti per una sola cosa. Ora la finestra e' una,
-- e la cassetta la apre e la chiude da li'.
local OrdersFrame = Addon:NewModule("OrdersFrame", "AceEvent-3.0", "AceTimer-3.0")
Addon.OrdersFrame = OrdersFrame

local Style = Addon.Style
local States = Addon.OrderStates
-- Il piede, dal basso: la fila dei bottoni (10-32: Send), la riga
-- della coda e degli esiti (40-52), poi la lista, che finisce a 60 dal fondo.
local ROW_HEIGHT = 40
local VISIBLE_ROWS = 8
local MAX_ACTIONS = 3
local CONFIRM_SECONDS = 4
-- Un bottone appena comparso sotto il mouse non prende clic per un attimo: a
-- craft finito, il secondo clic su Craft cadeva su Refuse (prova del 27/12).
local SETTLE_SECONDS = 0.8

local function store() return Addon.OrderStore end

local function settings()
    local profile = Addon.db and Addon.db.profile
    if not profile then return nil end
    profile.orders = type(profile.orders) == "table" and profile.orders or {}
    return profile.orders
end

local function recipeLabel(recipeKey)
    local data = Addon.Data
    if not (data and data.GetRecipeDisplayInfo) then return tostring(recipeKey) end
    local ok, info = pcall(data.GetRecipeDisplayInfo, data, recipeKey)
    return ok and info and info.label or ("recipe " .. tostring(recipeKey))
end

-- Una riga "part" e' un reagente che l'artigiano fa per le altre: si crafta e
-- non si consegna.
local function linesText(order)
    local parts = {}
    for i, line in ipairs(order.lines) do
        parts[i] = string.format("%dx %s%s", line.qty, recipeLabel(line.recipeKey), line.part and " (reagent)" or "")
    end
    return table.concat(parts, ", ")
end
OrdersFrame.LinesText = linesText

-- ---------------------------------------------------------------- l'altro

-- Con chi e' l'ordine: l'artigiano dei miei, chi ha chiesto di quelli per altri.
local function partnerOf(order)
    if order.side == States.OUT then return order.crafter end
    return order.requester
end

local ZONE_SECONDS = 30

-- Chiede al gioco il roster di gilda, che dice dove sono i compagni. Un roster
-- nuovo costa (Core, ProcessCoalescedGuildRosterUpdate), quindi solo quando il
-- giocatore guarda, non a ogni disegno, e solo se c'e' qualcuno da incontrare:
-- con le buste non serve sapere dov'e' nessuno. true se la richiesta e' partita.
function OrdersFrame.FreshenZones()
    local data = Addon.Data
    if not (data and data.RequestGuildRosterRefresh) then return false end
    for _, side in ipairs({ States.IN, States.OUT }) do
        for _, order in ipairs(store():List(side, true)) do
            if order.ask then return data:RequestGuildRosterRefresh("order-zones", { cooldown = ZONE_SECONDS }) == true end
        end
    end
    return false
end

-- Apre un sussurro a un compagno in linea, come il clic sul suo nome nella
-- scheda della ricetta. Offline non parte niente.
function OrdersFrame.WriteTo(memberKey)
    local data = Addon.Data
    if not (memberKey and data and data:IsMemberOnline(memberKey)) then return false end
    return Addon.ChatBox.Whisper(data:GetMemberKeyName(memberKey))
end

-- La riga del tooltip che dice dov'e', e che il clic gli scrive.
function OrdersFrame.AddPartnerLine(memberKey)
    if not memberKey then return end
    local who = Style.MemberName(memberKey)
    if not Addon.Data:IsMemberOnline(memberKey) then
        GameTooltip:AddLine(who .. " is offline.", 0.6, 0.6, 0.6, true)
        return
    end
    GameTooltip:AddLine(string.format("%s is %s. Click to write to them.", who, Style.MemberPlace(memberKey) or "online"),
        0.85, 0.85, 0.85, true)
    OrdersFrame.FreshenZones()
end

local function age(at)
    if not at then return "" end
    local seconds = math.max(0, ((_G.time and _G.time()) or os.time()) - at)
    if seconds < 60 then return "just now" end
    if seconds < 3600 then return string.format("%d min ago", math.floor(seconds / 60)) end
    if seconds < 86400 then return string.format("%d h ago", math.floor(seconds / 3600)) end
    return string.format("%d days ago", math.floor(seconds / 86400))
end

local function itemName(itemID)
    return Addon.ShoppingList and Addon.ShoppingList.ItemName(itemID) or ("item " .. tostring(itemID))
end

local function itemsText(detail)
    local parts = {}
    for itemID, count in pairs(detail) do parts[#parts + 1] = string.format("%d %s", count, itemName(itemID)) end
    table.sort(parts)
    return table.concat(parts, ", ")
end

-- "Tizio Rossi: materials for 2x Flask of the Titans"
local function describeJob(job)
    local order = store():GetOrder(job.orderKey)
    if not order then return tostring(job.to) end
    local what
    if #order.lines == 1 then
        what = string.format("%dx %s", order.lines[1].qty, recipeLabel(order.lines[1].recipeKey))
    else
        what = string.format("%d recipes", #order.lines)
    end
    local kinds = { req = "request for", mat = "materials for", dlv = "delivery of", ret = "return of" }
    return string.format("%s: %s %s", tostring(job.to), kinds[job.kind] or tostring(job.kind), what)
end

-- La riga della posta: cosa sta partendo, perche' la coda si e' fermata, o cosa
-- aspetta una cassetta. Testo e colore.
local function mailStatus()
    local send = Addon.MailSend
    local progress = send:GetProgress() or {}
    if progress.running and progress.confirming then
        return "The game asks you to confirm this mail: answer its window.", Style.GOLD
    elseif progress.running then
        local text
        if progress.batch and progress.of then
            text = string.format("Sending to %s: mail %d of %d", tostring(progress.to), progress.batch, progress.of)
        else
            text = string.format("Sending to %s", tostring(progress.to or "?"))
        end
        -- Di solito parte nello stesso secondo: se no, chi guarda deve sapere
        -- cosa si aspetta (27/12, "sembrava bloccato").
        if progress.slow then
            return text .. ": waiting for the mail server. Keep the mailbox open.", Style.GOLD
        end
        return text .. "..."
    elseif progress.done and progress.reason == "done" then
        return string.format("Sent %d mail(s).", progress.sent or 0), Style.GOOD
    elseif progress.done and progress.reason and progress.reason ~= "nothing" then
        local reason = send.REASONS[progress.reason] or tostring(progress.reason)
        if (progress.reason == "missing" or progress.reason == "locked") and type(progress.detail) == "table" then
            reason = reason .. (progress.reason == "locked" and " Needed: " or " Missing: ") .. itemsText(progress.detail) .. "."
        elseif progress.reason == "recipient" and progress.detail then
            reason = reason .. " (" .. tostring(progress.detail) .. ")"
        end
        return reason, Style.BAD
    end
    local pending = #store():PendingJobs()
    local list = Addon.ShoppingList
    local ready = list and list.ReadyOrderRows and #list:ReadyOrderRows() or 0
    if pending == 0 and ready == 0 then return "Nothing waiting to be sent.", Style.MUTED end
    local open = send:IsMailboxOpen()
    local parts = {}
    if pending > 0 then
        parts[#parts + 1] = (pending == 1 and "1 mail waiting" or string.format("%d mails waiting", pending))
            .. (open and ": click Send" or ": open a mailbox and click Send")
    end
    if ready > 0 then
        parts[#parts + 1] = (ready == 1 and "1 row ready for its crafter" or string.format("%d rows ready for their crafters", ready))
            .. (open and ": Send on the row" or ": Send on the row, at a mailbox")
    end
    return table.concat(parts, "; ") .. ".", open and Style.GOLD or nil
end
OrdersFrame.MailStatus = mailStatus

local function hasUnsentJob(order)
    for _, job in ipairs(store():JobsFor(order.key)) do
        if not job.sent then return true end
    end
    return false
end

local function isWorking(order)
    return order.status == "received" or order.status == "materials" or order.status == "crafting"
end
OrdersFrame.IsWorking = isWorking

-- Quando parte quello che e' in coda: da solo alla cassetta con l'opzione
-- accesa, altrimenti con Send.
local function leavesText()
    local db = Addon.db
    local options = db and db.profile and db.profile.orders
    if options and options.sendOnOpen then return "at the next mailbox you open" end
    return "with Send, at a mailbox"
end

local function countsText(counts)
    local parts = {}
    for itemID, count in pairs(counts or {}) do parts[#parts + 1] = string.format("%dx %s", count, itemName(itemID)) end
    table.sort(parts)
    return table.concat(parts, ", ")
end

-- "2 Empty Vial": quanti, senza la x, per le frasi della riga.
local function amountsText(counts)
    local parts = {}
    for itemID, count in pairs(counts or {}) do parts[#parts + 1] = string.format("%d %s", count, itemName(itemID)) end
    table.sort(parts)
    return table.concat(parts, ", ")
end

local function total(counts)
    local n = 0
    for _, count in pairs(counts or {}) do n = n + count end
    return n
end

-- I materiali che mette l'artigiano, in coda allo stato: chi riceve l'ordine
-- deve vederlo subito, non solo nel tooltip (l'utente, 27/12: "non si nota
-- bene quanta roba e' in carico al crafter"). Testo e, se ne mancano, colore.
local function suppliesSuffix(state)
    if not state.supplies then return "" end
    local text = ", you add " .. amountsText(state.supplies)
    if state.short then return text .. ": " .. total(state.short) .. " to get", Style.GOLD end
    return text
end

-- Il lato dell'artigiano: a che punto sono i materiali. Il secondo valore, se
-- c'e', e' il colore che prende il posto di quello dello stato.
local function incomingStatusText(order)
    local label = States.Label(order.side, order.status)
    -- Chiesto con Ask: i materiali li porta chi ha chiesto, o arrivano per posta.
    if order.status == "asked" then
        return label .. (next(order.bring or {}) and (": they bring " .. amountsText(order.bring)) or "")
    end
    if order.ask and order.status == "received" and (tonumber(order.of) or 0) == 0 and next(order.bring or {}) then
        local missing = Addon.Crafting and Addon.Crafting:MissingFromBags(order.bring)
        if not missing then return "Accepted: the materials are in your bags", Style.GOOD end
        return "Accepted, waiting for " .. amountsText(missing)
    end
    if order.warning and isWorking(order) then
        return label .. ": a mail held items it did not promise", Style.BAD
    end
    if order.delivering and isWorking(order) and hasUnsentJob(order) then
        return label .. ": the result leaves " .. leavesText()
    end
    local crafting = Addon.Crafting
    local state = isWorking(order) and crafting and crafting.SupplyState and crafting:SupplyState(order) or {}
    if state.missing then
        -- Arrivati, e poi usati da un altro craft o spariti dalla borsa: senza,
        -- Craft e Refuse restano spenti, e prima non lo diceva niente (27/12).
        return label .. ", but no longer in your bags: " .. amountsText(state.missing), Style.BAD
    end
    local suffix, color = suppliesSuffix(state)
    if order.status == "received" then
        local of, seen = tonumber(order.of) or 0, 0
        for n = 1, of do
            if order.batches[n] then seen = seen + 1 end
        end
        if of > 0 then return string.format("%s: %d of %d mails with materials", label, seen, of) .. suffix, color end
        if state.short then
            return label .. ": you provide all the materials, " .. total(state.short) .. " to get", Style.GOLD
        end
        return label .. ": you provide all the materials"
    end
    if order.status == "refused" and hasUnsentJob(order) then
        return label .. ": it goes back " .. leavesText()
    end
    if order.status == "crafting" then
        local done, all = 0, 0
        for _, line in ipairs(order.lines) do
            all = all + line.qty
            done = done + (line.qty - store():Remaining(order, line.recipeKey))
        end
        return string.format("%s: %d of %d crafted", label, math.max(0, done), all) .. suffix, color
    end
    return label .. suffix, color
end

-- Come arriva il risultato, se non e' la busta a chi ha ordinato.
local function deliveryText(order)
    if order.mode == "trade" then return "in person, with a trade" end
    if order.recipient then return "by mail to " .. order.recipient end
    if order.ask then return "in person, or by mail" end
    return nil
end

-- Lo stato, e quanto e' avanzata la spedizione: "Waiting to be sent: 1 of 2
-- mails sent".
function OrdersFrame.StatusText(order) return OrdersFrame.statusText(order) end
local function statusText(order)
    if order.side ~= States.OUT then return incomingStatusText(order) end
    local label = States.Label(order.side, order.status)
    local sent, total = 0, 0
    for _, job in ipairs(store():JobsFor(order.key)) do
        for _, envelope in ipairs(job.envelopes or {}) do
            total = total + 1
            if envelope.sentAt then sent = sent + 1 end
        end
    end
    if order.ask and order.status == "sent" then
        if order.onTheWay then return "Done: on its way by mail", Style.GOOD end
        return order.mode == "trade" and "Waiting for the crafter: meet to get it" or "Waiting for the crafter"
    end
    if order.status == "queued" then
        if sent > 0 then return string.format("%s: %d of %d mails sent", label, sent, total) end
        return label .. " at the next mailbox"
    end
    return label
end

OrdersFrame.statusText = statusText

local STATUS_COLOR = {
    out = {
        queued = Style.GOLD, sent = { 0.6, 0.8, 1 },
        delivered = Style.GOOD, returned = Style.BAD, closed = Style.MUTED, cancelled = Style.MUTED,
        asked = Style.GOLD, accepted = Style.GOOD, declined = Style.BAD,
    },
    ["in"] = {
        received = Style.GOLD, materials = Style.GOOD, crafting = { 0.6, 0.8, 1 }, shipped = Style.GOOD,
        refused = Style.BAD, returned = Style.MUTED, closed = Style.MUTED,
        asked = Style.GOLD, declined = Style.BAD, withdrawn = Style.MUTED,
    },
}

local function hasCrafted(order)
    for _, count in pairs(order.crafted or {}) do
        if (tonumber(count) or 0) > 0 then return true end
    end
    return false
end

-- Il tooltip di "Mail what's done": cosa parte, o perche' non si puo'.
local function partialTooltip(order, plan, why, detail)
    local to = tostring(order.recipient or order.requester)
    if not plan then
        if why == "missing" then
            return "What you crafted for this order is not all in your bags: " .. countsText(detail) .. "."
        elseif why == "no-item" then
            return string.format("%s makes no item to mail: hand it over with a trade.", recipeLabel(detail))
        elseif why == "no-reagents" then
            return string.format("Recipe Registry doesn't know the materials of %s, so it can't tell what is "
                .. "left over: mail it by hand.", recipeLabel(detail))
        end
        return "Nothing to send yet."
    end
    local lines = { string.format("You can't finish it: mails what you crafted to %s, with the materials you "
        .. "didn't use. At a mailbox it leaves now, otherwise %s. The order closes once it is sent.", to, leavesText()) }
    lines[#lines + 1] = "Crafted: " .. countsText(plan.pieces) .. "."
    if next(plan.back) then lines[#lines + 1] = "Back: " .. countsText(plan.back) .. "." end
    if next(plan.short) then
        lines[#lines + 1] = "Not in your bags, they stay: " .. countsText(plan.short) .. "."
    end
    return table.concat(lines, "\n")
end

-- Le azioni di una riga: { text, tooltip, func }.
function OrdersFrame:ActionsFor(order)
    local actions = {}
    local S = store()
    if order.side == States.OUT then
        if S:CanCancel(order) then
            actions[#actions + 1] = { text = "Cancel", width = 64,
                tooltip = "Nothing with items has left yet: the order is dropped from the queue.",
                func = function() S:Cancel(order.key) end }
        end
        -- Delivered e Returned si chiudono da soli (OrderStore, closeEnded).
        if order.status == "sent" then
            actions[#actions + 1] = { text = "Received", width = 76,
                tooltip = "Mark it done yourself, for example after a trade.",
                func = function() S:Close(order.key, "Marked as received") end }
        end
        return actions
    end

    -- Chiesto con Ask: prima di tutto un si' o un no.
    local Ask = Addon.OrderAsk
    if order.status == "asked" then
        actions[1] = { text = "Accept", width = 70,
            tooltip = "Tells " .. Style.MemberName(order.requester) .. " you'll do it. They bring you the materials, or mail them.",
            func = function() Ask:Answer(order.key, true) end }
        actions[2] = { text = "Decline", width = 70,
            tooltip = "Tells " .. Style.MemberName(order.requester) .. " you can't, so they can ask someone else.",
            func = function() Ask:Answer(order.key, false) end }
        return actions
    end

    -- Da destra: il Craft della riga (Refresh), poi il passo dopo, e Refuse
    -- per ultimo, lontano da tutti e due.
    if not isWorking(order) then return actions end
    local crafting = Addon.Crafting
    local to = tostring(order.recipient or order.requester)
    local handOver = { text = "Mark as traded", width = 100,
        tooltip = "Trade with " .. to .. ": the items go in the window by themselves, and this is done for you. Click it "
            .. "only if you handed the result over some other way: the order closes on your side.",
        func = function() S:HandOver(order.key) end }
    if order.warning then
        -- Prima si decide cosa fare di quello che e' arrivato in piu'.
        actions[#actions + 1] = { text = "Accept", width = 64,
            tooltip = "Go ahead with what arrived. The tooltip of the row says what was extra.",
            func = function() S:AcceptMaterials(order.key) end }
    elseif S:AllCrafted(order) or crafting:ResultInBags(order) then
        -- Il risultato c'e': fatto qui, o gia' nelle borse.
        if order.mode ~= "trade" then
            actions[#actions + 1] = { text = "Mail result", width = 84,
                tooltip = string.format("Puts what was ordered in a mail to %s, from your bags. At a mailbox it "
                    .. "leaves now, otherwise %s. The order closes once it is sent.", to, leavesText()),
                func = function() OrdersFrame:Deliver(order) end }
        end
        actions[#actions + 1] = handOver
    elseif not order.delivering and hasCrafted(order) then
        -- Fatto in parte e non si riesce a finire: i pezzi e i materiali non
        -- usati tornano indietro (l'utente, 27/12). Di persona basta dirlo.
        if order.mode ~= "trade" then
            local plan, why, detail = crafting:PartialDelivery(order)
            actions[#actions + 1] = { text = "Mail what's done", width = 112, confirm = true,
                disabled = plan == nil, tooltip = partialTooltip(order, plan, why, detail),
                func = function() OrdersFrame:DeliverPartial(order) end }
        else
            actions[#actions + 1] = { text = "Mark as traded", width = 100,
                tooltip = string.format("You can't finish it, and you gave %s what you crafted and the materials "
                    .. "you didn't use in a trade: the order closes on your side.", to),
                func = function() S:HandOver(order.key) end }
        end
    end
    -- Niente e' ancora arrivato: basta dirlo, senza una busta.
    if Ask and Ask:CanDecline(order) then
        actions[#actions + 1] = { text = "Decline", width = 70, confirm = true,
            tooltip = "Changed your mind: tells " .. Style.MemberName(order.requester) .. " you can't do it.",
            func = function() Ask:Answer(order.key, false) end }
        return actions
    end
    -- Dopo un craft non c'e' piu': i materiali sono diventati i pezzi fatti.
    local canRefuse, why, missing = crafting:CanRefuse(order)
    if canRefuse or why == "in-mailbox" then
        actions[#actions + 1] = { text = "Refuse", width = 64, confirm = true, disabled = not canRefuse,
            tooltip = canRefuse
                and ("Mails back what arrived, with a line saying you can't craft it. At a mailbox it leaves now, "
                    .. "otherwise " .. leavesText() .. ".")
                or ("What arrived goes back from your bags, and some of it is not there: " .. countsText(missing)
                    .. ". Still in the mailbox? Take it. Used for another craft? Get it again, then Refuse."),
            func = function()
                if S:Refuse(order.key) then Addon.MailSend:SendOrderNow(order.key) end
            end }
    end
    return actions
end

local function createRow(parent, index)
    local row = CreateFrame("Frame", nil, parent)
    row:SetHeight(ROW_HEIGHT)
    row:SetPoint("TOPLEFT", 0, -(index - 1) * ROW_HEIGHT)
    row:SetPoint("TOPRIGHT", 0, -(index - 1) * ROW_HEIGHT)
    row:EnableMouse(true)
    row.highlight = row:CreateTexture(nil, "HIGHLIGHT")
    row.highlight:SetAllPoints()
    row.highlight:SetColorTexture(1, 1, 1, 0.04)
    row.separator = row:CreateTexture(nil, "BORDER")
    row.separator:SetPoint("BOTTOMLEFT", 4, 0)
    row.separator:SetPoint("BOTTOMRIGHT", -4, 0)
    row.separator:SetHeight(1)
    row.separator:SetColorTexture(1, 1, 1, 0.06)

    row.buttons = {}
    for i = 1, MAX_ACTIONS do
        local button = Style.CreateButton(row, "", 70, 20)
        row.buttons[i] = button
    end
    row.title = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    row.title:SetPoint("TOPLEFT", 8, -5)
    row.title:SetJustifyH("LEFT")
    if row.title.SetWordWrap then row.title:SetWordWrap(false) end
    row.status = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.status:SetPoint("TOPLEFT", row.title, "BOTTOMLEFT", 0, -3)
    row.status:SetJustifyH("LEFT")
    if row.status.SetWordWrap then row.status:SetWordWrap(false) end

    -- Il craft di questo ordine, quante volte serve, in un clic (UI/CraftButton.lua).
    row.craft = Addon.CraftButton.Create(row, nil, 96, function(text, color)
        OrdersFrame:SetMessage(text, color)
    end, { compact = true, height = 20 })
    row.craft:Hide()

    row:SetScript("OnEnter", function(self) OrdersFrame:ShowOrderTooltip(self) end)
    row:SetScript("OnLeave", function() GameTooltip:Hide() end)
    row:SetScript("OnMouseUp", function(self, button)
        if button == "LeftButton" and self.order then OrdersFrame.WriteTo(partnerOf(self.order)) end
    end)
    return row
end

-- Il pannello "For others", costruito dentro parent: la finestra della lista
-- gli da' lo spazio sotto la barra del titolo, e lo mostra con la sua scheda.
-- opts.listBottom: dove finisce la lista degli ordini, contato dal fondo; sotto
-- la finestra mette i materiali che spettano all'artigiano.
function OrdersFrame:BuildPanel(parent, width, opts)
    if self.frame then return self.frame end
    local f = parent
    self.frame = f
    self.side = States.IN

    local header = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    header:SetPoint("TOPLEFT", 14, -54)
    header:SetText("Orders you craft for guildmates")
    -- Quelli chiusi stanno nella scheda History (UI/OrderHistory.lua).

    local listPanel = CreateFrame("Frame", nil, f, "BackdropTemplate")
    listPanel:SetPoint("TOPLEFT", 10, -74)
    listPanel:SetPoint("TOPRIGHT", -10, -74)
    listPanel:SetPoint("BOTTOM", f, "BOTTOM", 0, opts and opts.listBottom or 60)
    Style.Backdrop(listPanel, Style.COLOR_PANEL, Style.COLOR_BORDER)

    local scroll = CreateFrame("ScrollFrame", nil, listPanel, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 4, -4)
    scroll:SetPoint("BOTTOMRIGHT", -26, 4)
    local content = CreateFrame("Frame", nil, scroll)
    content:SetSize((width or 760) - 20 - 30, VISIBLE_ROWS * ROW_HEIGHT)
    scroll:SetScrollChild(content)
    -- Le righe scorrono: il gemello del bottone Craft non deve restare dov'era.
    scroll:HookScript("OnVerticalScroll", function()
        Addon.CraftButton.HideTwin()
        if Addon.Tutorial then Addon.Tutorial:Check() end
    end)
    f.scroll = scroll
    f.content = content
    f.rows = {}

    f.empty = listPanel:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    f.empty:SetPoint("CENTER")
    f.empty:SetWidth((width or 760) - 80)

    f.footer = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.footer:SetPoint("BOTTOMLEFT", 14, 40)
    f.footer:SetPoint("RIGHT", f, "RIGHT", -14, 0)
    f.footer:SetJustifyH("LEFT")
    if f.footer.SetWordWrap then f.footer:SetWordWrap(false) end
    -- Una riga sola: un motivo lungo si legge intero passandoci sopra, insieme
    -- a cosa c'e' in coda.
    local footerHover = CreateFrame("Frame", nil, f)
    footerHover:SetAllPoints(f.footer)
    footerHover:EnableMouse(true)
    footerHover:SetScript("OnEnter", function(self) OrdersFrame:ShowFooterTooltip(self) end)
    footerHover:SetScript("OnLeave", function() GameTooltip:Hide() end)

    f.send = OrdersFrame.CreateSendButton(f)
    f.send:SetPoint("BOTTOMRIGHT", -12, 10)
    -- Niente Craft in fondo: ogni ordine ha il suo (l'utente, 26/12).
    return f
end

-- Il bottone della coda, uguale nelle due schede: parte la coda
-- (MailSend:SendAll); durante l'invio e' Stop. Le righe della lista hanno il
-- loro Send.
--
-- Si vede solo quando serve. Fino al 27/12 era un "Send" sempre li' e quasi
-- sempre spento, e non si capiva a cosa servisse (l'utente): la coda si
-- riempie di rado (Mail result o Refuse lontano dalla cassetta, un invio
-- fermato a meta') e con "Send on open" parte da sola.
local SEND_MIN_WIDTH = 80

function OrdersFrame.CreateSendButton(parent)
    local button = Style.CreateButton(parent, "Send", SEND_MIN_WIDTH, 22)
    button:SetScript("OnClick", function()
        local send = Addon.MailSend
        if send:IsRunning() then send:Stop("stopped") else send:SendAll() end
    end)
    Style.Tooltip(button, "Mail waiting to be sent",
        "Results and returns you clicked away from a mailbox, and mail that stopped halfway. They leave by themselves "
        .. "when you open a mailbox, unless you turned that off in the options. The rows of your list leave only with "
        .. "the Send on their row. Mail can't be recalled.")
    return button
end

-- Lo stato del bottone: Stop durante l'invio; "Send waiting (N)" con qualcosa
-- in coda, acceso alla cassetta; nascosto se la coda e' vuota. Nascosto resta
-- largo 1, perche' in My list Search all gli e' agganciato e scivola a destra.
function OrdersFrame.UpdateSendButton(button)
    local send = Addon.MailSend
    local text
    if send:IsRunning() then
        text = "Stop"
        button:Enable()
    else
        local waiting = #store():PendingJobs()
        if waiting == 0 then
            button:SetWidth(1)
            button:Hide()
            return
        end
        text = string.format("Send waiting (%d)", waiting)
        if send:IsMailboxOpen() then button:Enable() else button:Disable() end
    end
    button:SetText(text)
    local label = button.label
    local textWidth = label and label.GetStringWidth and label:GetStringWidth() or 0
    button:SetWidth(math.max(SEND_MIN_WIDTH, math.ceil(textWidth) + 20))
    button:Show()
end

function OrdersFrame:ShowFooterTooltip(owner)
    local f = self.frame
    local text = f and f.footer:GetText()
    if not text or text == "" then return end
    GameTooltip:SetOwner(owner, "ANCHOR_TOP")
    GameTooltip:AddLine(text, 1, 1, 1, true)
    local jobs = store():PendingJobs()
    if #jobs > 0 then
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Waiting to be sent:", Style.GOLD[1], Style.GOLD[2], Style.GOLD[3])
        for i = 1, math.min(#jobs, 10) do
            GameTooltip:AddLine(describeJob(jobs[i]), 0.85, 0.85, 0.85, true)
        end
        if #jobs > 10 then GameTooltip:AddLine(string.format("and %d more", #jobs - 10), 0.6, 0.6, 0.6) end
    end
    GameTooltip:Show()
end

local MESSAGE_SECONDS = 8

-- Un esito da leggere al posto della riga in fondo, per qualche secondo.
function OrdersFrame:SetMessage(text, color)
    self.message = text and { text = text, color = color, at = (_G.GetTime and _G.GetTime()) or os.time() } or nil
    if self.messageTimer then self:CancelTimer(self.messageTimer, true) end
    self.messageTimer = self.ScheduleTimer and self:ScheduleTimer(function()
        self.messageTimer = nil
        self.message = nil
        self:Refresh()
    end, MESSAGE_SECONDS) or nil
    self:Refresh()
end

function OrdersFrame:CraftFor(order)
    local ok, reason, plan = Addon.Crafting:CraftNext(order.key)
    self:SetMessage(Addon.CraftButton.Describe(ok, reason, plan))
end

function OrdersFrame:Deliver(order)
    local ok, reason, detail = Addon.Crafting:Deliver(order.key)
    if ok then
        -- Alla cassetta parte subito, lui solo: "Mail result" e poi niente
        -- sembrava un bottone rotto (27/12).
        if Addon.MailSend:SendOrderNow(order.key) then return end
        self:SetMessage("The result is in the queue: it leaves from your bags " .. leavesText() .. ".")
        return
    end
    if reason == "missing" then
        self:SetMessage("Not in your bags yet: " .. countsText(detail) .. ".", Style.BAD)
    elseif reason == "no-item" then
        self:SetMessage(string.format("%s makes no item to mail: hand it over with a trade.", recipeLabel(detail)), Style.BAD)
    elseif reason == "queued" then
        self:SetMessage("The delivery is already waiting for a mailbox.")
    else
        self:SetMessage("This order can't be delivered now.", Style.BAD)
    end
end

function OrdersFrame:DeliverPartial(order)
    local ok, reason, detail = Addon.Crafting:DeliverPartial(order.key)
    if ok then
        if Addon.MailSend:SendOrderNow(order.key) then return end
        self:SetMessage("What you crafted is in the queue, with the unused materials: it leaves " .. leavesText() .. ".")
        return
    end
    if reason == "queued" then
        self:SetMessage("The delivery is already waiting for a mailbox.")
        return
    end
    self:SetMessage(partialTooltip(order, nil, reason, detail), Style.BAD)
end

-- side: "out" (gli ordini che ho chiesto, fra le righe di My list) o "in".
local function tabFor(side)
    return side == States.IN and "others" or "mine"
end

function OrdersFrame:Show(side)
    Addon.ShoppingListFrame:Show(tabFor(side or States.IN))
end

function OrdersFrame:Toggle()
    Addon.ShoppingListFrame:Toggle("others")
end

function OrdersFrame:ShowForMailbox(side)
    Addon.ShoppingListFrame:ShowForMailbox(tabFor(side))
end

local function clock()
    return (_G.GetTime and _G.GetTime()) or os.time()
end

-- Rifiutare manda indietro una busta: il primo clic chiede conferma.
function OrdersFrame:IsArmed(order, action)
    local armed = self.armed
    return armed and armed.key == order.key and armed.text == action.text and clock() - armed.at <= CONFIRM_SECONDS
end

function OrdersFrame:RunAction(order, action)
    if action.disabled or self:IsSettling(order) then return end
    if action.confirm and not self:IsArmed(order, action) then
        self.armed = { key = order.key, text = action.text, at = clock() }
        if self.ScheduleTimer then
            self:ScheduleTimer(function() self.armed = nil; self:Refresh() end, CONFIRM_SECONDS + 0.1)
        end
        self:Refresh()
        return
    end
    self.armed = nil
    action.func()
end

function OrdersFrame.StatusColor(order)
    local _, override = statusText(order)
    return override or (STATUS_COLOR[order.side] or {})[order.status] or Style.MUTED
end

function OrdersFrame:IsSettling(order)
    local untilAt = self.settling and self.settling[order.key]
    return untilAt ~= nil and clock() < untilAt
end

-- I bottoni di un ordine sono cambiati mentre era a schermo: per un attimo non
-- prendono clic, e poi si riaccendono. La prima volta che l'ordine si vede no.
function OrdersFrame:NoteActions(order, signature)
    self.signatures = self.signatures or {}
    self.settling = self.settling or {}
    local before = self.signatures[order.key]
    self.signatures[order.key] = signature
    if before == nil or before == signature then return end
    self.settling[order.key] = clock() + SETTLE_SECONDS
    if self.ScheduleTimer then
        self:ScheduleTimer(function()
            local frame = Addon.ShoppingListFrame
            if frame and frame.Refresh then frame:Refresh() else self:Refresh() end
        end, SETTLE_SECONDS + 0.05)
    end
end

-- Le azioni di una riga: bottoni da destra a sinistra; restituisce dove
-- finiscono. extra: quello che sta a destra delle azioni e conta per il
-- cambio (il Craft della riga).
function OrdersFrame:LayoutActions(row, order, buttons, right, extra)
    local actions = self:ActionsFor(order)
    local texts = { tostring(extra or "") }
    -- Conta cosa c'e' e dove, non se e' acceso: un bottone che si accende al
    -- suo posto non sorprende nessuno.
    for _, action in ipairs(actions) do texts[#texts + 1] = action.text end
    self:NoteActions(order, table.concat(texts, "|"))
    local settling = self:IsSettling(order)
    for b, button in ipairs(buttons) do
        local action = actions[b]
        button:ClearAllPoints()
        if action then
            button:SetText(self:IsArmed(order, action) and "Sure?" or action.text)
            button:SetWidth(action.width or 70)
            button:SetPoint("RIGHT", row, "RIGHT", right, 0)
            right = right - (action.width or 70) - 6
            if action.disabled or settling then button:Disable() else button:Enable() end
            button:SetScript("OnClick", function() OrdersFrame:RunAction(order, action) end)
            if action.tooltip then Style.Tooltip(button, action.text, action.tooltip)
            else button:SetScript("OnEnter", nil); button:SetScript("OnLeave", nil) end
            button:Show()
        else
            button:Hide()
        end
    end
    return right
end

function OrdersFrame:Refresh()
    local f = self.frame
    if not (f and f:IsVisible()) then return end
    local S = store()
    local orders = S:List(States.IN, true)

    for i, order in ipairs(orders) do
        local row = f.rows[i] or createRow(f.content, i)
        f.rows[i] = row
        row.order = order
        local who = Style.MemberName(order.requester)
        if order.recipient then who = string.format("%s (for %s)", who, order.recipient) end
        local place = order.ask and Style.MemberPlace(order.requester)
        if place then who = who .. " " .. Style.ColorText(place, Style.MUTED) end
        row.title:SetText(string.format("%s  %s  %s", who, Style.ColorText("·", Style.MUTED), linesText(order)))
        local text = statusText(order)
        row.status:SetText(Style.ColorText(text, OrdersFrame.StatusColor(order))
            .. Style.ColorText("  ·  " .. age(order.updatedAt), Style.MUTED))

        -- Il Craft a destra: finiti i craft, al suo posto c'e' il passo dopo.
        local right = -6
        local crafting = isWorking(order) and not order.warning and not S:AllCrafted(order)
        row.craft:ClearAllPoints()
        if crafting then
            row.craft.scope = order.key
            row.craft:SetPoint("RIGHT", row, "RIGHT", right, 0)
            right = right - 96 - 6
            row.craft:Show()
            Addon.CraftButton.Update(row.craft)
        else
            row.craft:Hide()
        end
        right = self:LayoutActions(row, order, row.buttons, right, crafting and "craft" or nil)
        row.title:SetPoint("RIGHT", row, "RIGHT", right - 6, 0)
        row.status:SetPoint("RIGHT", row, "RIGHT", right - 6, 0)
        row:Show()
    end
    for i = #orders + 1, #f.rows do f.rows[i]:Hide() end
    f.content:SetHeight(math.max(1, #orders * ROW_HEIGHT))
    if #orders == 0 then
        f.empty:SetText("No orders from guildmates. They show up here when someone asks you for a craft, or when you "
            .. "open a mailbox that has an order.")
        f.empty:Show()
    else
        f.empty:Hide()
    end

    local text, color
    if self.message then
        text, color = self.message.text, self.message.color
    else
        text, color = mailStatus()
    end
    f.footer:SetText(color and Style.ColorText(text, color) or text)
    OrdersFrame.UpdateSendButton(f.send)
    if Addon.Tutorial then Addon.Tutorial:Check() end
end

function OrdersFrame:ShowOrderTooltip(row)
    local order = row.order
    if not order then return end
    GameTooltip:SetOwner(row, "ANCHOR_CURSOR")
    GameTooltip:AddLine("Order " .. Addon.OrdersMailCodec.DisplayId(order.id))
    GameTooltip:AddLine(linesText(order), 1, 1, 1, true)
    local delivery = deliveryText(order)
    if delivery then GameTooltip:AddLine("Delivery: " .. delivery, 0.85, 0.85, 0.85, true) end
    OrdersFrame.AddPartnerLine(partnerOf(order))
    if order.side == States.IN and next(order.crafted or {}) then
        local made = {}
        for _, line in ipairs(order.lines) do
            made[#made + 1] = string.format("%d of %d %s", line.qty - store():Remaining(order, line.recipeKey),
                line.qty, recipeLabel(line.recipeKey))
        end
        GameTooltip:AddLine("Crafted: " .. table.concat(made, ", "), 0.85, 0.85, 0.85, true)
    end
    local supplies = {}
    for itemID in pairs(order.crafterSupplies or {}) do
        supplies[#supplies + 1] = itemName(itemID)
    end
    if #supplies > 0 then
        table.sort(supplies)
        local who = order.side == States.OUT and "The crafter provides: " or "You provide: "
        GameTooltip:AddLine(who .. table.concat(supplies, ", "), 0.85, 0.85, 0.85, true)
    end
    local crafting = Addon.Crafting
    if order.side == States.IN and isWorking(order) and crafting and crafting.SupplyState then
        local state = crafting:SupplyState(order)
        if state.supplies then
            GameTooltip:AddLine("For the crafts left you add " .. amountsText(state.supplies)
                .. (state.short and (": " .. amountsText(state.short) .. " to get") or ", and you have them") .. ".",
                state.short and Style.GOLD[1] or 0.85, state.short and Style.GOLD[2] or 0.85,
                state.short and Style.GOLD[3] or 0.85, true)
        end
        if state.missing then
            GameTooltip:AddLine("Arrived for this order and no longer in your bags: " .. amountsText(state.missing)
                .. ". Another craft may have used it: get it again to craft this one.",
                Style.BAD[1], Style.BAD[2], Style.BAD[3], true)
        end
    end
    if order.side == States.IN and next(order.bring or {}) and not next(order.arrived or {}) then
        GameTooltip:AddLine("They bring: " .. countsText(order.bring), 0.85, 0.85, 0.85, true)
    end
    if order.side == States.IN and next(order.arrived or {}) then
        local arrived = {}
        for itemID, count in pairs(order.arrived) do
            arrived[#arrived + 1] = string.format("%dx %s", count, itemName(itemID))
        end
        table.sort(arrived)
        GameTooltip:AddLine("Arrived: " .. table.concat(arrived, ", "), 0.85, 0.85, 0.85, true)
    end
    local unchecked = {}
    for n, batch in pairs(order.batches or {}) do
        if batch.checked == false and batch.ok ~= false then unchecked[#unchecked + 1] = n end
    end
    if #unchecked > 0 then
        table.sort(unchecked)
        local list = {}
        for i, n in ipairs(unchecked) do list[i] = tostring(n) end
        GameTooltip:AddLine(string.format("Mail %s already emptied when the addon read it: counted as its list says.",
            table.concat(list, ", ")), 0.6, 0.6, 0.6, true)
    end
    if order.warning then
        local diff = {}
        for itemID, delta in pairs(order.warning.diff or {}) do
            diff[#diff + 1] = string.format("%s %d %s", delta < 0 and "missing" or "extra", math.abs(delta), itemName(itemID))
        end
        table.sort(diff)
        GameTooltip:AddLine(string.format("Mail %d: %s", order.warning.batch or 0, table.concat(diff, ", ")),
            Style.BAD[1], Style.BAD[2], Style.BAD[3], true)
    end
    GameTooltip:AddLine(" ")
    for i = math.max(1, #order.history - 5), #order.history do
        local entry = order.history[i]
        GameTooltip:AddDoubleLine(entry.what, age(entry.at), 0.85, 0.85, 0.85, 0.6, 0.6, 0.6)
    end
    GameTooltip:Show()
end

function OrdersFrame:OnEnable()
    self:RegisterMessage(Addon.OrderStore.CHANGED_MESSAGE, "OnChanged")
    self:RegisterMessage(Addon.MailSend.CHANGED_MESSAGE, "OnChanged")
    self:RegisterEvent("PLAYER_ENTERING_WORLD", "OnEnteringWorld")
end

-- ---------------------------------------------------------------- il promemoria

-- Il promemoria in chat dopo il login e dopo un /reload, non a ogni cambio di
-- zona: qualche secondo dopo, quando la chat ha finito con i messaggi
-- dell'ingresso.
local REMIND_DELAY = 8

local KIND_ORDER = { "answer", "check", "craft", "deliver", "send", "materials" }
local KIND_TEXT = {
    answer = "to accept or decline",
    check = "to check",
    craft = "to craft",
    deliver = "ready to deliver",
    send = "waiting for Send at a mailbox",
    materials = "waiting for materials",
}

-- "1 to craft, 1 ready to deliver"
function OrdersFrame.PendingText(work)
    local parts = {}
    for _, kind in ipairs(KIND_ORDER) do
        local count = work and work.kinds[kind]
        if count and count > 0 then parts[#parts + 1] = string.format("%d %s", count, KIND_TEXT[kind]) end
    end
    return table.concat(parts, ", ")
end

-- Le righe del promemoria, o nil se non c'e' niente da fare. chat: con il
-- link per aprire la finestra (nei tooltip basta il clic).
function OrdersFrame.ReminderLines(work, chat)
    if not work or (work.mine == 0 and #work.others == 0) then return nil end
    local lines = {}
    if work.mine > 0 then
        local names = {}
        for i, name in ipairs(work.requesters) do
            if i > 3 then names[#names + 1] = "..." break end
            names[#names + 1] = Style.MemberName(name)
        end
        lines[#lines + 1] = string.format("%s for guildmates: %s (from %s).%s",
            work.mine == 1 and "1 craft order" or (work.mine .. " craft orders"), OrdersFrame.PendingText(work),
            table.concat(names, ", "),
            chat and (" See " .. (work.mine == 1 and "it" or "them") .. ": " .. Addon.ChatLink.Text("others") .. ".") or "")
    end
    for _, other in ipairs(work.others) do
        lines[#lines + 1] = string.format("%s has %s.", Style.MemberName(other.crafter),
            other.count == 1 and "1 craft order to follow" or (other.count .. " craft orders to follow"))
    end
    return lines
end

function OrdersFrame:OnEnteringWorld(_, isInitialLogin, isReloadingUi)
    if not (isInitialLogin or isReloadingUi) then return end
    self:ScheduleTimer("RemindPending", REMIND_DELAY)
end

function OrdersFrame:RemindPending()
    local lines = OrdersFrame.ReminderLines(store():PendingWork(), true)
    for _, line in ipairs(lines or {}) do Addon:Print(line) end
end

-- Quante righe hanno qualcosa da fare per me: il numero sulla scheda.
function OrdersFrame:OpenCount()
    return #store():List(States.IN, true)
end

function OrdersFrame:OnChanged()
    if self.refreshTimer then return end
    self.refreshTimer = self:ScheduleTimer(function()
        self.refreshTimer = nil
        self:Refresh()
        local window = Addon.ShoppingListFrame
        if window and window.OnListChanged then window:OnListChanged() end
        -- Il numero sul bottone Craft list della finestra principale.
        local ui = Addon.UI
        if ui and ui.UpdateOrdersBadge then ui:UpdateOrdersBadge() end
    end, 0.05)
end
