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
-- Il piede, dal basso: la fila dei bottoni (10-32: Craft next e Send), la riga
-- della coda e degli esiti (40-52), poi la lista, che finisce a 60 dal fondo.
local ROW_HEIGHT = 40
local VISIBLE_ROWS = 8
local MAX_ACTIONS = 3
local CONFIRM_SECONDS = 4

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
        if progress.batch and progress.of then
            return string.format("Sending to %s: mail %d of %d...", tostring(progress.to), progress.batch, progress.of)
        end
        return string.format("Sending to %s...", tostring(progress.to or "?"))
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
    local parts = {}
    if ready > 0 then
        parts[#parts + 1] = ready == 1 and "1 row ready for its crafter" or string.format("%d rows ready for their crafters", ready)
    end
    if pending > 0 then
        parts[#parts + 1] = pending == 1 and "1 mail job waiting" or string.format("%d mail jobs waiting", pending)
    end
    local what = table.concat(parts, ", ")
    if send:IsMailboxOpen() then return what .. ": click Send.", Style.GOLD end
    return what .. ": open a mailbox and click Send."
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

-- Il lato dell'artigiano: a che punto sono i materiali. Il secondo valore, se
-- c'e', e' il colore che prende il posto di quello dello stato.
local function incomingStatusText(order)
    local label = States.Label(order.side, order.status)
    if order.warning and isWorking(order) then
        return label .. ": a mail held items it did not promise", Style.BAD
    end
    if order.delivering and isWorking(order) and hasUnsentJob(order) then
        return label .. ": the delivery leaves from the next mailbox you open"
    end
    if order.status == "received" then
        local of, seen = tonumber(order.of) or 0, 0
        for n = 1, of do
            if order.batches[n] then seen = seen + 1 end
        end
        if of > 0 then return string.format("%s: %d of %d mails with materials", label, seen, of) end
        return label .. ": you provide all the materials"
    end
    if order.status == "refused" and hasUnsentJob(order) then
        return label .. ": it goes back from the next mailbox you open"
    end
    if order.status == "crafting" then
        local done, total = 0, 0
        for _, line in ipairs(order.lines) do
            total = total + line.qty
            done = done + (line.qty - store():Remaining(order, line.recipeKey))
        end
        return string.format("%s: %d of %d crafted", label, math.max(0, done), total)
    end
    return label
end

-- Come arriva il risultato, se non e' la busta a chi ha ordinato.
local function deliveryText(order)
    if order.mode == "trade" then return "in person, with a trade" end
    if order.recipient then return "by mail to " .. order.recipient end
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
    },
    ["in"] = {
        received = Style.GOLD, materials = Style.GOOD, crafting = { 0.6, 0.8, 1 }, shipped = Style.GOOD,
        refused = Style.BAD, returned = Style.MUTED, closed = Style.MUTED,
    },
}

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
        if order.status == "sent" then
            actions[#actions + 1] = { text = "Received", width = 76,
                tooltip = "Mark it done yourself, for example after a trade.",
                func = function() S:Close(order.key, "Marked as received") end }
        elseif order.status == "delivered" or order.status == "returned" then
            actions[#actions + 1] = { text = "Close", width = 64, func = function() S:Close(order.key) end }
        end
        return actions
    end

    local working = isWorking(order)
    local refuse = { text = "Refuse", width = 64, confirm = true,
        tooltip = "Mails back what arrived, with a line saying you can't craft it. Take the materials from the mailbox first: they leave from your bags.",
        func = function() S:Refuse(order.key) end }
    local handOver = { text = "Handed over", width = 86,
        tooltip = "You gave it in a trade: the order is done on your side.",
        func = function() S:HandOver(order.key) end }
    if order.warning and working then
        -- Prima si decide cosa fare di quello che e' arrivato in piu'.
        actions[#actions + 1] = { text = "Accept", width = 64,
            tooltip = "Go ahead with what arrived. The tooltip of the row says what was extra.",
            func = function() S:AcceptMaterials(order.key) end }
        actions[#actions + 1] = refuse
    elseif working then
        -- Craftare non e' un'azione qui: ogni riga ha il suo bottone Craft.
        local allCrafted = S:AllCrafted(order)
        if order.mode == "trade" then
            actions[#actions + 1] = handOver
        else
            actions[#actions + 1] = { text = "Deliver", width = 64,
                tooltip = string.format("Queues a mail with what was ordered to %s. It leaves from the next mailbox you open, "
                    .. "from your bags.", tostring(order.recipient or order.requester)),
                func = function() OrdersFrame:Deliver(order) end }
            if allCrafted then actions[#actions + 1] = handOver end
        end
        actions[#actions + 1] = refuse
    elseif order.status == "returned" or order.status == "shipped" then
        actions[#actions + 1] = { text = "Close", width = 64, func = function() S:Close(order.key) end }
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

    f.showClosed = Style.CreateCheck(f, "Show closed", function() OrdersFrame:Refresh() end)
    f.showClosed:SetPoint("TOPRIGHT", -110, -48)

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
    scroll:HookScript("OnVerticalScroll", function() Addon.CraftButton.HideTwin() end)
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

    -- Il craft degli ordini ricevuti, dal piu' vecchio.
    f.craftButton = Addon.CraftButton.Create(f, "orders", 200, function(text, color)
        OrdersFrame:SetMessage(text, color)
    end)
    f.craftButton:SetPoint("BOTTOMLEFT", 12, 10)
    return f
end

-- Send, uguale nelle due schede: le righe pronte diventano ordini e parte la
-- coda (MailSend:SendAll); durante l'invio e' Stop.
function OrdersFrame.CreateSendButton(parent)
    local button = Style.CreateButton(parent, "Send", 80, 22)
    button:SetScript("OnClick", function()
        local send = Addon.MailSend
        if send:IsRunning() then send:Stop("stopped") else send:SendAll() end
    end)
    Style.Tooltip(button, "Send",
        "With a mailbox open, the rows of your list that are ready become orders, one per crafter, and leave with "
        .. "everything else waiting: requests, materials, deliveries. Mail can't be recalled.")
    return button
end

-- Lo stato di Send, per i due bottoni: acceso alla cassetta con qualcosa da
-- spedire, Stop durante l'invio.
function OrdersFrame.UpdateSendButton(button)
    local send = Addon.MailSend
    if send:IsRunning() then
        button:SetText("Stop")
        button:Enable()
        return
    end
    button:SetText("Send")
    if send:IsMailboxOpen() and send:HasWork() then button:Enable() else button:Disable() end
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
        self:SetMessage("Delivery queued: it leaves from your bags at the next mailbox you open.")
        return
    end
    if reason == "missing" then
        local parts = {}
        for itemID, count in pairs(detail) do parts[#parts + 1] = string.format("%dx %s", count, itemName(itemID)) end
        table.sort(parts)
        self:SetMessage("Not in your bags yet: " .. table.concat(parts, ", ") .. ".", Style.BAD)
    elseif reason == "no-item" then
        self:SetMessage(string.format("%s makes no item to mail: hand it over with a trade.", recipeLabel(detail)), Style.BAD)
    elseif reason == "queued" then
        self:SetMessage("The delivery is already waiting for a mailbox.")
    else
        self:SetMessage("This order can't be delivered now.", Style.BAD)
    end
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

-- Le azioni di una riga: bottoni da destra a sinistra; restituisce dove finiscono.
function OrdersFrame:LayoutActions(row, order, buttons, right)
    local actions = self:ActionsFor(order)
    for b, button in ipairs(buttons) do
        local action = actions[b]
        button:ClearAllPoints()
        if action then
            button:SetText(self:IsArmed(order, action) and "Sure?" or action.text)
            button:SetWidth(action.width or 70)
            button:SetPoint("RIGHT", row, "RIGHT", right, 0)
            right = right - (action.width or 70) - 6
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
    local orders = S:List(States.IN, not f.showClosed:GetChecked())

    for i, order in ipairs(orders) do
        local row = f.rows[i] or createRow(f.content, i)
        f.rows[i] = row
        row.order = order
        local who = Style.MemberName(order.requester)
        if order.recipient then who = string.format("%s (for %s)", who, order.recipient) end
        row.title:SetText(string.format("%s  %s  %s", who, Style.ColorText("·", Style.MUTED), linesText(order)))
        local text = statusText(order)
        row.status:SetText(Style.ColorText(text, OrdersFrame.StatusColor(order))
            .. Style.ColorText("  ·  " .. age(order.updatedAt), Style.MUTED))

        local right = self:LayoutActions(row, order, row.buttons, -6)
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
        row.title:SetPoint("RIGHT", row, "RIGHT", right - 6, 0)
        row.status:SetPoint("RIGHT", row, "RIGHT", right - 6, 0)
        row:Show()
    end
    for i = #orders + 1, #f.rows do f.rows[i]:Hide() end
    f.content:SetHeight(math.max(1, #orders * ROW_HEIGHT))
    if #orders == 0 then
        f.empty:SetText("No orders from guildmates. They show up here when you open a mailbox that has one.")
        f.empty:Show()
    else
        f.empty:Hide()
    end

    Addon.CraftButton.Update(f.craftButton)
    local text, color
    if self.message then
        text, color = self.message.text, self.message.color
    else
        text, color = mailStatus()
    end
    f.footer:SetText(color and Style.ColorText(text, color) or text)
    OrdersFrame.UpdateSendButton(f.send)
end

function OrdersFrame:ShowOrderTooltip(row)
    local order = row.order
    if not order then return end
    GameTooltip:SetOwner(row, "ANCHOR_CURSOR")
    GameTooltip:AddLine(string.format("Order %s", order.id))
    GameTooltip:AddLine(linesText(order), 1, 1, 1, true)
    local delivery = deliveryText(order)
    if delivery then GameTooltip:AddLine("Delivery: " .. delivery, 0.85, 0.85, 0.85, true) end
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
    end, 0.05)
end
