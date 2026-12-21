local Addon = _G.RecipeRegistry
local MailScan = Addon:NewModule("MailScan", "AceEvent-3.0", "AceTimer-3.0")
Addon.MailScan = MailScan

-- La cassetta letta per gli ordini: riconosce le buste d'ordine e le passa
-- all'archivio (OrderStore:RecordMail), che sa cosa farne sui due lati.
--
-- Si legge il testo solo delle buste il cui oggetto comincia con "Craft order":
-- la posta normale non si tocca. Leggere il testo segna la busta come letta,
-- come aprirla; per le buste d'ordine va bene, e' l'addon che le sta aprendo.
-- Le buste rimandate indietro (scadute o respinte) sono le mie che tornano, e
-- non sono ordini nuovi: si saltano.
--
-- Open All di Blizzard prende gli allegati di tutte le buste, uno ogni 0,15 s, e
-- le lascia in cassetta vuote. Per leggere le buste d'ordine prima che si
-- svuotino ci si aggancia a C_Mail.SetOpeningAll, che Open All chiama prima di
-- prendere il primo oggetto, e alle due funzioni che prendono gli oggetti
-- (TakeInboxItem, AutoLootMailItem), che usano anche il clic a mano e gli
-- addon della posta. Una busta trovata gia' vuota vale per quello che dice il
-- suo elenco (OrderStore:RecordMail).
--
-- Ogni chiamata al gioco passa da self.api, che la spec sostituisce.
local Codec = Addon.OrdersMailCodec

local SUBJECT_PATTERN = "^Craft order (%w+)"
local SCAN_DELAY = 0.2
MailScan.SCANNED_MESSAGE = "RR_MAIL_SCANNED"
local ATTACHMENTS_MAX_RECEIVE = 16

local function defaultApi()
    local api = {}
    function api.NumItems()
        return _G.GetInboxNumItems and (_G.GetInboxNumItems()) or 0
    end
    function api.Header(index)
        local _, _, sender, subject, _, _, _, itemCount, _, wasReturned = _G.GetInboxHeaderInfo(index)
        return { sender = sender, subject = subject, itemCount = itemCount or 0, wasReturned = wasReturned == true }
    end
    function api.Text(index)
        local body = _G.GetInboxText(index)
        return body
    end
    function api.Items(index)
        local items = {}
        for slot = 1, ATTACHMENTS_MAX_RECEIVE do
            local _, itemID, _, count = _G.GetInboxItem(index, slot)
            if itemID then items[itemID] = (items[itemID] or 0) + (count or 0) end
        end
        return items
    end
    -- Il mittente come chiave del registro. Arriva com'e' se il registro lo
    -- conosce; altrimenti, se arriva il solo nome, il membro con quel nome, se ce
    -- n'e' uno solo.
    function api.ResolveMember(name)
        local data = Addon.Data
        if type(name) ~= "string" or name == "" or not data then return name end
        if data.GetMember and data:GetMember(name) then return name end
        if name:find(" ", 1, true) or not data.GetSortedMemberKeys then return name end
        local found
        for _, key in ipairs(data:GetSortedMemberKeys(true) or {}) do
            if key:match("^(%S+)") == name then
                if found then return name end
                found = key
            end
        end
        return found or name
    end
    function api.RecipeName(recipeKey)
        local data = Addon.Data
        if not (data and data.GetRecipeDisplayInfo) then return nil end
        local ok, info = pcall(data.GetRecipeDisplayInfo, data, recipeKey)
        return ok and info and info.label or nil
    end
    return api
end

function MailScan:OnInitialize()
    self.api = self.api or defaultApi()
end

function MailScan:SetApi(api)
    self.api = api
end

local function readMail(api, store, index)
    local header = api.Header(index)
    local id = type(header.subject) == "string" and header.subject:match(SUBJECT_PATTERN)
    if not id or header.wasReturned or not header.sender then return nil end
    local marker = Codec.Decode(api.Text(index) or "")
    if not marker or marker.orderId ~= id then return nil end
    return store:RecordMail({
        sender = api.ResolveMember(header.sender),
        marker = marker,
        attachments = (header.itemCount or 0) > 0 and api.Items(index) or {},
    })
end

-- Scorre la cassetta. Restituisce le novita', una per busta mai vista prima.
-- Una busta che fa saltare qualcosa si salta e finisce nel log: le altre si
-- leggono lo stesso.
function MailScan:Scan()
    local api, store = self.api, Addon.OrderStore
    local events = {}
    for index = 1, api.NumItems() do
        local ok, event = pcall(readMail, api, store, index)
        if not ok then
            if Addon.Trace then Addon:Trace("orders", "mail", index, "unreadable", tostring(event)) end
        elseif event then
            events[#events + 1] = event
        end
    end
    return events
end

local function linesText(order, recipeName)
    local parts = {}
    for i, line in ipairs(order.lines or {}) do
        parts[i] = string.format("%dx %s", line.qty, recipeName(line.recipeKey) or ("recipe " .. tostring(line.recipeKey)))
    end
    return table.concat(parts, ", ")
end

-- Una riga in chat per novita': chi, cosa, a che punto.
function MailScan:Describe(event)
    local order = event.order
    local what = linesText(order, self.api.RecipeName)
    if event.what == "new-order" then
        return string.format("New craft order from %s: %s.", order.requester, what)
    elseif event.what == "materials" then
        return string.format("Materials for %s's order (%s): mail %d of %d arrived.",
            order.requester, what, event.batch or 0, order.of or 0)
    elseif event.what == "mismatch" then
        return string.format("A mail of %s's order (%s) held items it did not promise: check it in /rr orders.",
            order.requester, what)
    elseif event.what == "delivered" then
        return string.format("%s delivered your order: %s.", order.crafter, what)
    elseif event.what == "returned" then
        return string.format("%s can't craft your order (%s) and sent it back.", order.crafter, what)
    elseif event.what == "request" then
        return string.format("Craft order request from %s: %s.", order.requester, what)
    end
    return nil
end

function MailScan:ScanAndReport()
    if self.scanTimer then
        if self.CancelTimer then self:CancelTimer(self.scanTimer) end
        self.scanTimer = nil
    end
    if not self.mailboxOpen then return end
    local ok, events = pcall(self.Scan, self)
    if not ok then
        if Addon.Trace then Addon:Trace("orders", "mail scan failed", tostring(events)) end
        return
    end
    self:Report(events)
end

-- Una busta sola, subito: sta per perdere un allegato.
function MailScan:ReadOne(index)
    if not self.mailboxOpen or type(index) ~= "number" then return end
    local ok, event = pcall(readMail, self.api, Addon.OrderStore, index)
    if not ok then
        if Addon.Trace then Addon:Trace("orders", "mail", index, "unreadable", tostring(event)) end
        return
    end
    if event then self:Report({ event }) end
end

function MailScan:Report(events)
    for _, event in ipairs(events) do
        local text = self:Describe(event)
        if text then Addon:Print(text) end
    end
    self.lastEvents = events
    if #events > 0 and self.SendMessage then self:SendMessage(MailScan.SCANNED_MESSAGE, events) end
end

-- Le novita' della cassetta aperta che toccano l'artigiano: ordini nuovi,
-- materiali arrivati, buste diverse da come promesse.
function MailScan.IsIncoming(event)
    return event and event.order and event.order.side == "in"
end

function MailScan:ScheduleScan(delay)
    if self.scanTimer then return end
    self.scanTimer = self:ScheduleTimer("ScanAndReport", delay or SCAN_DELAY)
end

-- Open All comincia (on) o finisce. Comincia: si legge tutto adesso, e la coda
-- delle spedizioni si ferma, perche' gli oggetti presi finiscono nelle borse da
-- cui la coda sta allegando.
function MailScan:OnOpeningAll(on)
    self.openingAll = on and true or false
    if not on then return end
    local sender = Addon.MailSend
    if sender and sender.IsRunning and sender:IsRunning() then sender:Stop("opening-all") end
    self:ScanAndReport()
end

function MailScan:InstallHooks()
    if self.hooked or type(_G.hooksecurefunc) ~= "function" then return end
    self.hooked = true
    local mail = _G.C_Mail
    if mail and type(mail.SetOpeningAll) == "function" then
        pcall(_G.hooksecurefunc, mail, "SetOpeningAll", function(on) MailScan:OnOpeningAll(on) end)
    end
    for _, name in ipairs({ "TakeInboxItem", "AutoLootMailItem" }) do
        if type(_G[name]) == "function" then
            pcall(_G.hooksecurefunc, name, function(index) MailScan:ReadOne(index) end)
        end
    end
end

function MailScan:OnEnable()
    pcall(self.RegisterEvent, self, "MAIL_SHOW", "OnMailShow")
    pcall(self.RegisterEvent, self, "MAIL_CLOSED", "OnMailClosed")
    pcall(self.RegisterEvent, self, "MAIL_INBOX_UPDATE", "OnInboxUpdate")
    self:InstallHooks()
end

function MailScan:OnMailShow()
    self.mailboxOpen = true
    self:ScheduleScan(SCAN_DELAY)
end

-- La cassetta arriva a pezzi: un aggiornamento per ogni gruppo di buste
-- caricato, e uno per ogni oggetto preso.
function MailScan:OnInboxUpdate()
    if self.mailboxOpen then self:ScheduleScan(SCAN_DELAY) end
end

function MailScan:OnMailClosed()
    self.mailboxOpen = false
    self.openingAll = false
    if self.scanTimer then
        self:CancelTimer(self.scanTimer)
        self.scanTimer = nil
    end
end
