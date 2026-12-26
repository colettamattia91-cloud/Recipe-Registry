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

-- "Craft order #K7Q2MD: ...", e senza il cancelletto quelle di prima del 26/12.
local SUBJECT_PATTERN = "^Craft order #?(%w+)"
local SCAN_DELAY = 0.2
-- Lo stesso passo di Open All di Blizzard (OPEN_ALL_MAIL_MIN_DELAY).
local TAKE_DELAY = 0.15
MailScan.TAKEN_MESSAGE = "RR_MAIL_TAKEN"
MailScan.SCANNED_MESSAGE = "RR_MAIL_SCANNED"
local ATTACHMENTS_MAX_RECEIVE = 16

local function defaultApi()
    local api = {}
    function api.NumItems()
        return _G.GetInboxNumItems and (_G.GetInboxNumItems()) or 0
    end
    function api.Header(index)
        local _, _, sender, subject, _, cod, _, itemCount, _, wasReturned, _, _, isGM = _G.GetInboxHeaderInfo(index)
        return { sender = sender, subject = subject, itemCount = itemCount or 0, wasReturned = wasReturned == true,
            cod = tonumber(cod) or 0, isGM = isGM == true }
    end
    -- Il primo allegato ancora in busta, o nil.
    function api.FirstAttachment(index)
        for slot = 1, ATTACHMENTS_MAX_RECEIVE do
            local has = _G.HasInboxItem and _G.HasInboxItem(index, slot)
            if has == nil then has = (select(2, _G.GetInboxItem(index, slot))) ~= nil end
            if has then return slot end
        end
        return nil
    end
    function api.Take(index, slot) _G.TakeInboxItem(index, slot) end
    function api.FreeBagSlots()
        local container = _G.C_Container
        if container and container.CalculateTotalNumberOfFreeBagSlots then
            return tonumber(container.CalculateTotalNumberOfFreeBagSlots()) or 0
        end
        return 1
    end
    function api.CursorHasItem() return _G.CursorHasItem and _G.CursorHasItem() or false end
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
    if not self.taking then self:StartTaking() end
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
    self:StopTaking("opening-all")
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
    self:HookOpenMail()
end

-- La busta aperta: OpenMailFrame:Update() la scrive, e dopo si toglie la riga
-- per l'addon (CleanOpenMail). Blizzard la chiama sempre sulla finestra
-- (MailFrame.lua di Forever, OpenMailMixin:Update). La finestra della posta non
-- si carica a richiesta, ma se all'avvio mancasse si riprova alla cassetta.
function MailScan:HookOpenMail()
    if self.openHooked or type(_G.hooksecurefunc) ~= "function" then return end
    local open = _G.OpenMailFrame
    if type(open) ~= "table" or type(open.Update) ~= "function" then return end
    self.openHooked = pcall(_G.hooksecurefunc, open, "Update", function() MailScan:CleanOpenMail() end)
end

-- Chi ha l'addon legge solo la lettera: l'etichetta e il marcatore in fondo a
-- una busta d'ordine non si mostrano (l'utente, 26/12: per chi non e' tecnico
-- quella riga sembrava un errore). Il testo vero resta com'e', per l'addon che
-- lo rilegge e per chi non ha l'addon. La finestra mostra il testo senza markup
-- (SetText con ignoreMarkup), e cosi' si riscrive.
function MailScan:CleanOpenMail()
    local inbox, text = _G.InboxFrame, _G.OpenMailBodyText
    -- Chiusa, la busta aperta e' 0 o nil.
    local index = type(inbox) == "table" and tonumber(inbox.openMailID) or 0
    if index < 1 or type(text) ~= "table" or type(text.SetText) ~= "function" then return end
    local ok, body = pcall(self.api.Text, index)
    if not ok or type(body) ~= "string" then return end
    local clean, found = Codec.HumanText(body)
    if found then pcall(text.SetText, text, clean, true) end
end

function MailScan:OnEnable()
    pcall(self.RegisterEvent, self, "MAIL_SHOW", "OnMailShow")
    pcall(self.RegisterEvent, self, "MAIL_CLOSED", "OnMailClosed")
    pcall(self.RegisterEvent, self, "MAIL_INBOX_UPDATE", "OnInboxUpdate")
    self:InstallHooks()
end

function MailScan:OnMailShow()
    self.mailboxOpen = true
    self:HookOpenMail()
    self:ScheduleScan(SCAN_DELAY)
end

-- La cassetta arriva a pezzi: un aggiornamento per ogni gruppo di buste
-- caricato, e uno per ogni oggetto preso.
function MailScan:OnInboxUpdate()
    if self.mailboxOpen then self:ScheduleScan(SCAN_DELAY) end
end

-- ---------------------------------------------------------------- i materiali in borsa

-- Gli allegati delle buste d'ordine si prendono da soli, come fa Open All di
-- Blizzard: TakeInboxItem da un timer, uno ogni 0,15 s, senza un clic per
-- oggetto, fermandosi a borse piene. Solo le buste d'ordine per me: i
-- materiali di un ordine che faccio, il risultato o la restituzione di uno che
-- ho chiesto. La posta normale resta com'e', e le buste in contrassegno o dei
-- GM si aprono a mano anche per Blizzard. Le buste restano in cassetta, perche'
-- hanno il testo; il loro elenco dice gia' all'archivio cosa portavano.
local function settings()
    local db = Addon.db
    return db and db.profile and db.profile.orders or {}
end

function MailScan:IsTaking() return self.taking ~= nil end

-- La prossima busta d'ordine con un allegato: indice e posto, o nil.
function MailScan:NextAttachment()
    local api = self.api
    for index = 1, api.NumItems() do
        local header = api.Header(index)
        local id = type(header.subject) == "string" and header.subject:match(SUBJECT_PATTERN)
        if id and not header.wasReturned and not header.isGM and (header.cod or 0) == 0
            and (header.itemCount or 0) > 0 then
            local marker = Codec.Decode(api.Text(index) or "")
            if marker and marker.orderId == id then
                local slot = api.FirstAttachment(index)
                if slot then return index, slot end
            end
        end
    end
    return nil
end

-- Parte se c'e' qualcosa da prendere e nessun altro sta usando la cassetta.
function MailScan:StartTaking()
    if self.taking or not self.mailboxOpen or self.openingAll then return false end
    if settings().takeMaterials == false then return false end
    local sender = Addon.MailSend
    if sender and sender.IsRunning and sender:IsRunning() then return false end
    if not self:NextAttachment() then return false end
    self.taking = { taken = 0 }
    self:TakeNext()
    return true
end

function MailScan:TakeNext()
    local job = self.taking
    if not job then return end
    job.timer = nil
    local sender = Addon.MailSend
    if not self.mailboxOpen or self.openingAll or (sender and sender.IsRunning and sender:IsRunning()) then
        return self:StopTaking("interrupted")
    end
    if self.api.CursorHasItem() then
        job.timer = self:ScheduleTimer("TakeNext", TAKE_DELAY)
        return
    end
    local index, slot = self:NextAttachment()
    if not index then return self:StopTaking("done") end
    if self.api.FreeBagSlots() <= 0 then return self:StopTaking("bags-full") end
    -- La busta si legge prima che perda l'allegato (lo fa anche l'aggancio a
    -- TakeInboxItem, ma una spec non ce l'ha).
    self:ReadOne(index)
    local ok = pcall(self.api.Take, index, slot)
    if not ok then return self:StopTaking("failed") end
    job.taken = job.taken + 1
    job.timer = self:ScheduleTimer("TakeNext", TAKE_DELAY)
end

function MailScan:StopTaking(reason)
    local job = self.taking
    if not job then return end
    if job.timer and self.CancelTimer then self:CancelTimer(job.timer) end
    self.taking = nil
    self.lastTaken = { taken = job.taken, reason = reason }
    if job.taken > 0 then
        Addon:Print(string.format("Took %d item(s) from craft order mails.", job.taken))
    end
    if reason == "bags-full" then
        Addon:Print("Your bags are full: the rest of the order mails waits in the mailbox.")
    end
    if self.SendMessage then self:SendMessage(MailScan.TAKEN_MESSAGE, self.lastTaken) end
    -- Con l'invio automatico la coda aspettava che la cassetta fosse libera.
    local sender = Addon.MailSend
    if reason == "done" and settings().sendOnOpen and self.mailboxOpen and sender and sender.HasWork
        and sender:HasWork() and not sender:IsRunning() then
        self:ScheduleTimer(function()
            if MailScan.mailboxOpen and not MailScan.taking then sender:SendAll() end
        end, 0.5)
    end
end

function MailScan:OnMailClosed()
    self:StopTaking("closed")
    self.mailboxOpen = false
    self.openingAll = false
    if self.scanTimer then
        self:CancelTimer(self.scanTimer)
        self.scanTimer = nil
    end
end
