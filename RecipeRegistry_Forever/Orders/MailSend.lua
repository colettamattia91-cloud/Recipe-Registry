local Addon = _G.RecipeRegistry
local MailSend = Addon:NewModule("MailSend", "AceEvent-3.0", "AceTimer-3.0")
Addon.MailSend = MailSend

-- La coda che spedisce da sola, con la cassetta aperta.
--
-- Svuota i lavori di OrderStore uno alla volta, busta per busta: sceglie le pile
-- (MailPlan), divide quella che serve in uno spazio libero, allega, spedisce e
-- aspetta l'esito prima della busta dopo. E' quello che fa TSM su Forever
-- (LibTSMService/Source/Mail/Internal/Send.lua): un thread che aspetta gli eventi.
-- Qui il thread e' una coroutine, ripresa dagli eventi e dai timer.
--
-- I paletti, perche' la posta non si richiama indietro:
--   * parte solo con la cassetta aperta, e si ferma se si chiude;
--   * non parte se nella scheda di invio ci sono gia' allegati o testo scritto a
--     mano: quel lavoro e' del giocatore, e l'invio riuscito lo cancellerebbe;
--   * spedisce solo a chi e' nel registro della gilda;
--   * allega solo gli oggetti della busta, e prima di spedire controlla che gli
--     allegati siano esattamente quelli;
--   * al primo errore si ferma e dice perche'.
--
-- Ogni chiamata al gioco passa da self.api, che la spec sostituisce.
local Plan = Addon.OrdersMailPlan
local Compose = Addon.OrdersMailCompose
local Compat = Addon.Compat

-- Un errore che ferma la coda con un motivo. Sale fuori dalla coroutine e lo
-- raccoglie Resume: in Lua 5.1 (e in WoW) una coroutine non puo' fare yield
-- dentro un pcall, quindi niente pcall qui dentro, e lo stop e' un errore.
local Stop = {}
local function fail(reason, detail)
    error({ [Stop] = true, reason = reason, detail = detail }, 0)
end

local CHANGED_MESSAGE = "RR_MAIL_SEND_CHANGED"
MailSend.CHANGED_MESSAGE = CHANGED_MESSAGE

-- Le tappe dell'invio nel registro di debug, scope "orders": il 27/12 una
-- consegna e' rimasta "in attesa di conferma" senza la finestra di Blizzard,
-- e il registro diceva solo come era finita.
local function trace(fmt, ...)
    if Addon.Tracef then pcall(Addon.Tracef, Addon, "orders", fmt, ...) end
end

local ATTACHMENTS_MAX = 12
local SEND_TIMEOUT = 20
-- Quanto si aspetta il giocatore quando il server chiede di confermare la busta.
local CONFIRM_TIMEOUT = 60
-- Il server risponde di solito nello stesso secondo: dopo questo la finestrella
-- dice che si sta aspettando lui, invece di restare su "Sending..." muta.
local SLOW_AFTER = 3
local SPLIT_TIMEOUT = 3

-- Le ragioni di uno stop, come si leggono.
local REASONS = {
    ["closed"] = "The mailbox was closed.",
    ["stopped"] = "Stopped.",
    ["busy"] = "The mailbox is busy, try again in a moment.",
    ["opening-all"] = "Open All is taking your mail: send when it has finished.",
    ["taking"] = "The addon is taking materials from craft order mails: send when it has finished.",
    ["compose-in-use"] = "Finish or clear the mail you are writing first.",
    ["not-ready"] = "This row is not ready to leave: check its materials and its crafter.",
    ["cursor-busy"] = "Something is on the cursor.",
    ["recipient"] = "The recipient is not in the guild registry.",
    ["missing"] = "Some materials are not in your bags.",
    ["locked"] = "Some materials are locked in your bags: attached to a mail you are writing, or being moved. Clear the mail and Send again.",
    ["too-many-stacks"] = "The materials are spread over too many stacks: stack them and try again.",
    ["no-free-slot"] = "A stack has to be split and your bags are full.",
    ["split-timeout"] = "A stack could not be split.",
    ["attach-failed"] = "An item could not be attached.",
    ["attach-mismatch"] = "The attachments did not match the order, nothing was sent.",
    ["tsm-send-tab"] = "The attachments were taken away. TSM's Send tab takes every attachment into its own list: switch TSM to its Inbox tab, take our materials out of its send list, then Send again.",
    ["confirm-declined"] = "The game asked you to confirm the mail and no confirmation came. If you confirmed it later, the mail has left: check before sending again.",
    ["money"] = "Not enough money for the postage.",
    ["mail-failed"] = "The mail could not be sent.",
    ["timeout"] = "The mail server did not answer.",
    ["compose"] = "The mail text could not be written.",
    ["error"] = "Something went wrong.",
}
MailSend.REASONS = REASONS

-- ---------------------------------------------------------------- il gioco

local function containerApi()
    return _G.C_Container
end

local function defaultApi()
    local api = {}

    function api.NumBags() return _G.NUM_BAG_SLOTS or 4 end
    -- Le borse equipaggiate compresa quella dei reagenti, che il client di
    -- Forever conosce (NUM_REAGENTBAG_SLOTS nel suo Constants.lua): i materiali
    -- di un ordine ci stanno spesso, e saltarla li dava per mancanti.
    function api.NumEquippedBags() return _G.NUM_TOTAL_EQUIPPED_BAG_SLOTS or api.NumBags() end

    -- Le pile utilizzabili e gli spazi liberi nelle borse normali. Le borse
    -- speciali (erbe, incantesimi, reagenti) non prendono qualunque cosa: una
    -- pila divisa ci andrebbe solo se e' del tipo giusto, quindi i loro spazi
    -- liberi non si contano; le loro pile si'. locked: quanto c'e' di bloccato
    -- per oggetto (allegato a una busta, a meta' di uno spostamento), per dire
    -- "bloccato" invece di "manca".
    function api.ReadBags()
        local C = containerApi()
        local slots, free, locked = {}, {}, {}
        if not C then return slots, free, locked end
        local normal = api.NumBags()
        for bag = 0, api.NumEquippedBags() do
            local numSlots = C.GetContainerNumSlots(bag) or 0
            local _, family = C.GetContainerNumFreeSlots(bag)
            for slot = 1, numSlots do
                local info = C.GetContainerItemInfo(bag, slot)
                if info then
                    if info.isLocked then
                        if info.itemID then locked[info.itemID] = (locked[info.itemID] or 0) + (info.stackCount or 0) end
                    elseif not info.isBound then
                        slots[#slots + 1] = { bag = bag, slot = slot, itemID = info.itemID, count = info.stackCount }
                    end
                elseif (family or 0) == 0 and bag <= normal then
                    free[#free + 1] = { bag = bag, slot = slot }
                end
            end
        end
        return slots, free, locked
    end

    function api.SlotInfo(bag, slot)
        local C = containerApi()
        local info = C and C.GetContainerItemInfo(bag, slot)
        if not info then return nil end
        return { itemID = info.itemID, count = info.stackCount, locked = info.isLocked }
    end

    function api.Split(bag, slot, count) containerApi().SplitContainerItem(bag, slot, count) end
    function api.Pickup(bag, slot) containerApi().PickupContainerItem(bag, slot) end
    function api.CursorHasItem() return _G.CursorHasItem and _G.CursorHasItem() or false end
    function api.ClearCursor() if _G.ClearCursor then _G.ClearCursor() end end
    function api.Attach() _G.ClickSendMailItemButton() end

    -- Gli allegati della scheda di invio, id -> quantita', e quanti sono.
    function api.Attachments()
        local items, n = {}, 0
        for i = 1, ATTACHMENTS_MAX do
            local _, itemID, _, count = _G.GetSendMailItem(i)
            if itemID then
                items[itemID] = (items[itemID] or 0) + (count or 0)
                n = n + 1
            end
        end
        return items, n
    end

    function api.ComposeText()
        local function text(box) return box and box.GetText and box:GetText() or "" end
        return text(_G.SendMailNameEditBox) .. text(_G.SendMailSubjectEditBox) .. text(_G.SendMailBodyEditBox)
    end

    function api.ClearSendMail() if _G.ClearSendMail then _G.ClearSendMail() end end
    function api.SetSendMailShowing(shown) if _G.SetSendMailShowing then _G.SetSendMailShowing(shown) end end
    -- La finestra della posta a schermo. Un'altra finestra a sinistra (un
    -- mestiere) la chiude, e MAIL_CLOSED in quel caso non e' arrivato (27/12):
    -- senza questo la coda credeva la cassetta aperta e spediva nel vuoto. TSM
    -- la sposta fuori dallo schermo ma la lascia aperta, e per lui vale.
    function api.IsMailFrameShown()
        local frame = _G.MailFrame
        if not (frame and frame.IsShown) then return true end
        return frame:IsShown() == true
    end
    function api.HookMailFrameHide(callback)
        local frame = _G.MailFrame
        if not (frame and frame.HookScript) then return false end
        frame:HookScript("OnHide", callback)
        return true
    end
    function api.IsSendTabShown()
        local frame = _G.MailFrame
        return frame ~= nil and frame.activeSubFrame ~= nil and frame.activeSubFrame == _G.SendMailFrame
    end
    -- L'interfaccia della posta di TSM a schermo. La sua scheda Send si prende ogni
    -- allegato e svuota il modulo d'invio; quale scheda sia aperta TSM non lo dice.
    function api.IsTSMMailingShown()
        local tsm = _G.TSM_API
        if type(tsm) ~= "table" or type(tsm.IsUIVisible) ~= "function" then return false end
        local ok, shown = pcall(tsm.IsUIVisible, "MAILING")
        return ok and shown == true
    end
    function api.IsCommandPending()
        local mail = _G.C_Mail
        return mail and mail.IsCommandPending and mail.IsCommandPending() or false
    end
    function api.Price() return _G.GetSendMailPrice and _G.GetSendMailPrice() or 0 end
    function api.Money() return _G.GetMoney and _G.GetMoney() or 0 end
    function api.SendMail(to, subject, body) _G.SendMail(to, subject, body) end

    function api.RecipeName(recipeKey)
        local data = Addon.Data
        if not (data and data.GetRecipeDisplayInfo) then return nil end
        local ok, info = pcall(data.GetRecipeDisplayInfo, data, recipeKey)
        return ok and info and info.label or nil
    end
    function api.ItemName(itemID)
        local name = Compat and Compat.GetItemInfo and Compat.GetItemInfo(itemID)
        return name
    end

    -- A chi si puo' spedire da soli: a chi e' nel registro, cioe' a un membro
    -- della gilda di cui l'addon conosce le professioni.
    function api.IsKnownRecipient(name)
        local data = Addon.Data
        if not data then return false end
        if data.GetMember and data:GetMember(name) then return true end
        if data.GetGuildMemberMeta and data:GetGuildMemberMeta(name) then return true end
        return false
    end
    return api
end

-- ---------------------------------------------------------------- stato

function MailSend:OnInitialize()
    self.api = self.api or defaultApi()
    self.mailboxOpen = false
end

function MailSend:SetApi(api)
    self.api = api
end

-- Aperta per l'evento e a schermo: MAIL_SHOW da solo non basta (api.IsMailFrameShown).
function MailSend:IsMailboxOpen()
    if not self.mailboxOpen then return false end
    if self.api.IsMailFrameShown and not self.api.IsMailFrameShown() then return false end
    return true
end
function MailSend:IsRunning() return self.co ~= nil end

-- Quello che la finestrella mostra: in corso, quale busta, perche' si e' fermata.
function MailSend:GetProgress()
    return self.progress or {}
end

function MailSend:Changed()
    if self.SendMessage then self:SendMessage(CHANGED_MESSAGE) end
end

local function store() return Addon.OrderStore end

-- ---------------------------------------------------------------- partenza

-- I lavori in coda che questo invio spedisce: tutti, o solo quelli degli
-- ordini in only (chiave -> true), per il Send di una riga.
local function pendingFor(only)
    local out = {}
    for _, job in ipairs(store():PendingJobs()) do
        if not only or only[job.orderKey] then out[#out + 1] = job end
    end
    return out
end

-- Si puo' partire adesso? Restituisce true, o false e il motivo. anyWork:
-- non serve che ci sia gia' qualcosa in coda (il Send di una riga ce lo
-- mette dopo). only: contano solo i lavori di quegli ordini.
function MailSend:CanStart(anyWork, only)
    if self.co then return false, "running" end
    if not self:IsMailboxOpen() then return false, "closed" end
    if Addon.MailScan and Addon.MailScan.openingAll then return false, "opening-all" end
    if Addon.MailScan and Addon.MailScan.IsTaking and Addon.MailScan:IsTaking() then return false, "taking" end
    if not anyWork and #pendingFor(only) == 0 then return false, "nothing" end
    local _, attached = self.api.Attachments()
    if attached > 0 or (self.api.ComposeText() or "") ~= "" then return false, "compose-in-use" end
    if self.api.CursorHasItem() then return false, "cursor-busy" end
    return true
end

-- C'e' qualcosa che Send spedirebbe: i lavori in coda (consegne,
-- restituzioni, buste rimaste a meta'). Le righe della lista no: partono
-- solo dal loro Send.
function MailSend:HasWork()
    return #store():PendingJobs() > 0
end

-- Il Send in fondo: parte la coda. Le righe pronte della lista non ci entrano
-- piu': con un ordine pronto e non ancora voluto, un Send per spedire altro lo
-- mandava via lo stesso (l'utente, 27/12). Ognuna ha il suo Send (SendRow).
function MailSend:SendAll()
    return self:Start()
end

local function refuse(self, reason)
    self.progress = { done = true, reason = reason }
    self:Changed()
    return false, reason
end

-- Il Send di una riga di un compagno: quella riga diventa un ordine
-- (OrderStore:QueueFromList) e parte lui solo. Il resto della lista resta, e
-- la coda pure.
-- Il bottone di un ordine (Mail result, Refuse) alla cassetta: parte subito
-- lui solo, come il Send di una riga. Lontano dalla cassetta resta in coda
-- per il Send. true se e' partito.
--
-- Con la coda gia' in moto parte nello stesso giro: prima restava in coda fino
-- a un altro clic, e sembrava non partire (27/12).
function MailSend:SendOrderNow(orderKey)
    if not (orderKey and self:IsMailboxOpen()) then return false end
    if self.co then
        if self.stopRequested then return false end
        if self.only then self.only[orderKey] = true end
        self:Changed()
        return true
    end
    local only = { [orderKey] = true }
    if not self:CanStart(false, only) then return false end
    return self:Start(only) == true
end

function MailSend:SendRow(entry)
    local ok, reason = self:CanStart(true)
    if not ok then return refuse(self, reason) end
    local list = Addon.ShoppingList
    -- Una riga gia' chiesta con Ask: l'ordine c'e', partono i suoi materiali,
    -- quelli di tutte le righe chieste insieme.
    if list and list.IsAsked and list:IsAsked(entry) then
        local orderKey = entry.asked
        local queued, why = Addon.OrderAsk:QueueMaterials(orderKey)
        if not queued then return refuse(self, why) end
        return self:Start({ [orderKey] = true })
    end
    if not (entry and list and list.ReadyOrderRows) or #list:ReadyOrderRows(entry) == 0 then
        return refuse(self, "not-ready")
    end
    local created, failed = store():QueueFromList(entry)
    self.lastQueued = { created = created, failed = failed }
    if #created == 0 then
        return refuse(self, failed[1] and failed[1].reason or "not-ready")
    end
    local only = {}
    for _, order in ipairs(created) do only[order.key] = true end
    return self:Start(only)
end

-- only: le chiavi degli ordini da spedire (SendRow); nil, tutta la coda.
function MailSend:Start(only)
    local ok, reason = self:CanStart(false, only)
    if not ok then return refuse(self, reason) end
    self.only = only
    trace("send-start jobs=%d only=%s", #pendingFor(only), tostring(only ~= nil))
    self.stopRequested = false
    self.progress = { running = true, sent = 0, mails = {} }
    self.sendTabWasShown = self.api.IsSendTabShown()
    self.api.SetSendMailShowing(true)
    self.co = coroutine.create(function() return self:RunQueue() end)
    self:Changed()
    self:Resume()
    return true
end

-- Una busta gia' consegnata al server non si ferma piu': la coda ne aspetta
-- l'esito con le regole di sempre, la segna, e lo stop vale subito dopo.
-- Fermarsi prima la lascerebbe "da spedire", e il clic seguente la rispedirebbe.
-- Mentre il gioco chiede conferma la busta non e' ancora partita: uno stop
-- (la cassetta chiusa) la ferma li', e la sua conferma il gioco la annulla.
-- Prima aspettava, e una cassetta riaperta ripuliva gli allegati: sembrava
-- partita (27/12).
function MailSend:Confirming()
    return self.progress ~= nil and self.progress.confirming == true
end

function MailSend:Stop(reason)
    if not self.co then return end
    self.stopRequested = reason or "stopped"
    if self.waiting and (not self.awaitingResult or self:Confirming()) then self:OnWaitEvent("stop") end
end

function MailSend:Resume(...)
    if not self.co then return end
    local ok, err = coroutine.resume(self.co, ...)
    if not ok then
        self.co = nil
        if type(err) == "table" and err[Stop] then
            self:Finish(err.reason, err.detail)
        else
            self:Finish("error", tostring(err))
        end
        return
    end
    if self.co and coroutine.status(self.co) == "dead" then
        self.co = nil
    end
end

function MailSend:Finish(reason, detail)
    self.co = nil
    self.only = nil
    self.waiting = nil
    self.awaitingResult = false
    if self.waitTimer then self:CancelTimer(self.waitTimer); self.waitTimer = nil end
    self:StopSlowTimer()
    if reason and reason ~= "done" then
        -- Quello che era gia' allegato torna nelle borse: una busta a meta' non
        -- deve restare nella scheda pronta a partire con un clic del giocatore.
        self.api.ClearSendMail()
        if self.api.CursorHasItem() then self.api.ClearCursor() end
    end
    if self.mailboxOpen then self.api.SetSendMailShowing(self.sendTabWasShown == true) end
    local progress = self.progress or {}
    progress.running = false
    progress.done = true
    progress.reason = reason
    progress.detail = detail
    self.progress = progress
    if reason and reason ~= "done" and Addon.Trace then
        Addon:Trace("orders", "mail queue stopped", reason, tostring(detail))
    end
    self:Report(progress)
    self:Changed()
end

-- ---------------------------------------------------------------- l'esito in chat

-- Le buste partono in un attimo, e la finestrella lo dice solo finche' resta
-- aperta: l'esito va anche in chat (l'utente, 27/12: "spesso e' talmente veloce
-- che neanche ci si accorge di averli inviati").
local function shortName(name)
    local Style = Addon.Style
    return Style and Style.MemberName and Style.MemberName(name) or tostring(name)
end

-- "Sent 3 mails: order #K7Q2MD to Tizio (2 mails), the result of order
-- #ABC234 to Caio." mails: { { kind, to, orderId, count } }; nil se nessuna.
function MailSend.SentText(mails)
    local Codec = Addon.OrdersMailCodec
    local parts, total = {}, 0
    for _, mail in ipairs(mails or {}) do
        total = total + mail.count
        local id, who = Codec.DisplayId(mail.orderId), shortName(mail.to)
        local text
        if mail.kind == Codec.KIND_DELIVERY then
            text = string.format("the result of order %s to %s", id, who)
        elseif mail.kind == Codec.KIND_RETURN then
            text = string.format("the materials of order %s back to %s", id, who)
        else
            text = string.format("order %s to %s", id, who)
        end
        if mail.count > 1 then text = text .. string.format(" (%d mails)", mail.count) end
        parts[#parts + 1] = text
    end
    if total == 0 then return nil end
    return string.format("Sent %s: %s.", total == 1 and "1 mail" or (total .. " mails"), table.concat(parts, ", "))
end

function MailSend:Report(progress)
    if not Addon.Print then return end
    local sent = MailSend.SentText(progress.mails)
    local reason = progress.reason
    if reason == nil or reason == "done" then
        if sent then Addon:Print(sent) end
        return
    end
    local why = REASONS[reason] or tostring(reason)
    Addon:Print(sent and (sent .. " Then sending stopped: " .. why) or ("Craft order mails not sent: " .. why))
end

-- ---------------------------------------------------------------- attese

-- Dentro la coroutine: aspetta uno degli eventi, o il tempo. Restituisce il nome
-- dell'evento o "timeout". Se nel frattempo qualcuno ha chiesto di fermarsi (la
-- cassetta chiusa, il bottone Stop) non torna: la coda finisce li'.
function MailSend:Wait(events, timeout)
    self.waiting = events or {}
    self.waitTimer = self:ScheduleTimer(function()
        self.waitTimer = nil
        self:OnWaitEvent("timeout")
    end, timeout or 1)
    local result = coroutine.yield()
    if (not self.awaitingResult or self:Confirming()) and (result == "stop" or self.stopRequested) then
        fail(self.stopRequested or "stopped")
    end
    return result
end

local function noteConfirm()
    local info
    local secure = _G.C_SecureTransfer
    if secure and secure.GetMailSendInfo then
        local ok, value = pcall(secure.GetMailSendInfo)
        if ok and type(value) == "table" then info = value end
    end
    trace("confirm asked target=%s money=%s", tostring(info and info.target), tostring(info and info.sendMoney))
    local timer = _G.C_Timer
    if timer and timer.After then
        timer.After(1, function()
            local dialog = _G.SecureTransferDialog
            local ok, shown = pcall(function() return dialog and dialog:IsShown() end)
            trace("confirm dialog shown=%s", ok and tostring(shown) or "unknown")
        end)
    end
end

function MailSend:OnWaitEvent(event, ...)
    if self.co and event ~= "timeout" and event ~= "BAG_UPDATE_DELAYED" then
        trace("mail-event %s waiting=%s", tostring(event), tostring(self.waiting ~= nil))
        if event == "SECURE_TRANSFER_CONFIRM_SEND_MAIL" then noteConfirm() end
    end
    if not self.co or not self.waiting then return end
    if event ~= "timeout" and event ~= "stop" and not self.waiting[event] then return end
    self.waiting = nil
    if self.waitTimer then self:CancelTimer(self.waitTimer); self.waitTimer = nil end
    self:Resume(event, ...)
end

function MailSend:WaitUntil(test, timeout)
    local waited = 0
    while waited < timeout do
        if test() then return true end
        self:Wait({}, 0.1)
        waited = waited + 0.1
    end
    return test()
end

-- ---------------------------------------------------------------- la coda

function MailSend:CheckStop()
    if self.stopRequested then fail(self.stopRequested) end
end

function MailSend:RunQueue()
    while true do
        self:CheckStop()
        local job = pendingFor(self.only)[1]
        if not job then break end
        self:RunJob(job)
    end
    self:Finish("done")
end

-- Un materiale che manca solo perche' la sua pila e' bloccata non manca: e'
-- allegato alla busta che si sta scrivendo, o a meta' di uno spostamento. Il
-- giocatore lo vede in borsa, e "manca" lo mandava a cercare quello che ha.
local function missingOrLocked(reason, what, locked)
    if reason ~= "missing" or type(what) ~= "table" or type(locked) ~= "table" then return reason, what end
    for itemID in pairs(what) do
        if (locked[itemID] or 0) > 0 then return "locked", what end
    end
    return reason, what
end

function MailSend:RunJob(job)
    local order = store():GetOrder(job.orderKey)
    if not order then fail("error", "order missing") end
    -- L'alt a cui va una consegna puo' non essere nel registro (fuori gilda, o
    -- senza professioni): lo ha scelto chi ha ordinato, e quello si' che e' noto.
    local namedAlt = order.recipient ~= nil and job.to == order.recipient
        and self.api.IsKnownRecipient(order.requester)
    if not (namedAlt or self.api.IsKnownRecipient(job.to)) then fail("recipient", job.to) end
    self.progress.to = job.to
    self.progress.orderId = order.id

    if not next(job.items) then
        self:SendEnvelope(order, job, nil, nil, {})
        store():MarkSent(job, nil)
        return
    end

    if not job.envelopes then
        local slots, free, locked = self.api.ReadBags()
        local envelopes, reason, what = Plan.ForOrder(slots, job.items, #free)
        if not envelopes then fail(missingOrLocked(reason, what, locked)) end
        store():SetEnvelopes(job, envelopes)
    end

    while true do
        self:CheckStop()
        local index, envelope = store():NextEnvelope(job)
        if not index then break end
        self.progress.batch, self.progress.of = index, #job.envelopes
        self:Changed()
        local slots, free, locked = self.api.ReadBags()
        local attachments, reason, what = Plan.ForEnvelope(slots, envelope.items, #free)
        if not attachments then fail(missingOrLocked(reason, what, locked)) end
        self:AttachAll(attachments, free)
        self:SendEnvelope(order, job, index, #job.envelopes, envelope.items)
        store():MarkSent(job, index)
        self:Wait({ BAG_UPDATE_DELAYED = true }, 2)
    end
end

-- Mette gli allegati nella scheda di invio. free: gli spazi liberi, per le pile
-- da dividere.
function MailSend:AttachAll(attachments, free)
    local api = self.api
    local freeIndex = 0
    for _, attachment in ipairs(attachments) do
        self:CheckStop()
        if api.CursorHasItem() then fail("cursor-busy") end
        local _, before = api.Attachments()
        local bag, slot = attachment.bag, attachment.slot
        if attachment.split then
            freeIndex = freeIndex + 1
            local target = free[freeIndex]
            if not target then fail("no-free-slot") end
            api.Split(bag, slot, attachment.count)
            api.Pickup(target.bag, target.slot)
            local landed = self:WaitUntil(function()
                local info = api.SlotInfo(target.bag, target.slot)
                return info ~= nil and info.itemID == attachment.itemID
                    and info.count == attachment.count and not info.locked
            end, SPLIT_TIMEOUT)
            if not landed then
                if api.CursorHasItem() then api.ClearCursor() end
                fail("split-timeout")
            end
            bag, slot = target.bag, target.slot
        end
        api.Pickup(bag, slot)
        api.Attach()
        local attached = self:WaitUntil(function()
            local _, now = api.Attachments()
            return now > before
        end, 2)
        if not attached then
            if api.CursorHasItem() then api.ClearCursor() end
            fail(api.IsTSMMailingShown() and "tsm-send-tab" or "attach-failed")
        end
    end
end

-- Aspetta l'esito della busta appena spedita.
--
-- Un esito vale per questa busta solo se la scheda di invio si e' svuotata: il
-- client toglie gli allegati quando la busta parte (SendMailFrame_Reset di
-- Blizzard pulisce solo i campi di testo). Un MAIL_SUCCESS arrivato con gli
-- allegati ancora li' e' della busta prima, in ritardo, e scambiarlo per questo
-- segnerebbe spedita una busta che il server potrebbe ancora rifiutare.
--
-- Se l'esito non arriva affatto vale lo stesso segno: allegati spariti, busta
-- partita. Fermarsi li' la farebbe rispedire al prossimo clic.
--
-- Oggetti a uno "sconosciuto": il server non spedisce, chiede conferma in una
-- finestra protetta di Blizzard (SECURE_TRANSFER_CONFIRM_SEND_MAIL), che un
-- addon non puo' ne' toccare ne' leggere. Se il giocatore accetta arriva
-- l'esito di sempre; se chiude, non arriva niente. Si aspetta piu' a lungo, e
-- la finestrella dice di confermare.
function MailSend:AwaitResult(items)
    self.awaitingResult = true
    self:AwaitResultOf(items)
    self.awaitingResult = false
end

function MailSend:AwaitResultOf(items)
    local api = self.api
    local hasItems = next(items) ~= nil
    local remaining = SEND_TIMEOUT
    -- Gli allegati spariti valgono "partita" solo se la cassetta e' rimasta la
    -- stessa: chiusa o riaperta, il client li rimette in borsa da solo, e la
    -- busta sembrava partita senza esserlo (27/12, la Minor Mana Potion).
    -- Niente pcall qui (dentro c'e' lo yield): il timer lo spegne anche Finish.
    local session = self.mailSession
    self.slowTimer = self:ScheduleTimer(function()
        self.slowTimer = nil
        if self.progress and self.progress.running then
            self.progress.slow = true
            self:Changed()
        end
    end, SLOW_AFTER)
    self:AwaitLoop(api, hasItems, remaining, session)
    self:StopSlowTimer()
end

function MailSend:StopSlowTimer()
    if self.slowTimer then self:CancelTimer(self.slowTimer); self.slowTimer = nil end
    if self.progress then self.progress.slow = nil end
end

function MailSend:AwaitLoop(api, hasItems, remaining, session)
    local events = {
        MAIL_SEND_SUCCESS = true, MAIL_SUCCESS = true, MAIL_FAILED = true,
        SECURE_TRANSFER_CONFIRM_SEND_MAIL = true, SECURE_TRANSFER_CANCEL = true,
    }
    while true do
        local result = self:Wait(events, remaining)
        if result == "MAIL_FAILED" then fail("mail-failed") end
        if result == "SECURE_TRANSFER_CANCEL" then fail("confirm-declined") end
        if result == "SECURE_TRANSFER_CONFIRM_SEND_MAIL" then
            self.progress.confirming = true
            self:Changed()
            remaining = CONFIRM_TIMEOUT
        elseif result == "timeout" then
            local _, still = api.Attachments()
            local sameBox = session == self.mailSession and not self.stopRequested and self:IsMailboxOpen()
            if hasItems and still == 0 and sameBox then return end
            if self.progress.confirming then fail("confirm-declined") end
            -- Senza risposta la busta resta da spedire. Se nel frattempo e'
            -- arrivato uno stop (la cassetta chiusa), al giocatore serve quello.
            fail(self.stopRequested or "timeout")
        else
            self.progress.confirming = nil
            if not hasItems then return end
            for _ = 1, 10 do
                local _, still = api.Attachments()
                if still == 0 then return end
                if self:Wait({ MAIL_FAILED = true }, 0.1) == "MAIL_FAILED" then fail("mail-failed") end
            end
            remaining = math.max(1, remaining - 1)
        end
    end
end

function MailSend:SendEnvelope(order, job, batch, of, items)
    local api = self.api
    if next(items) then
        local attached, n = api.Attachments()
        if n == 0 and api.IsTSMMailingShown() then fail("tsm-send-tab") end
        for itemID, count in pairs(items) do
            if attached[itemID] ~= count then fail("attach-mismatch") end
        end
        for itemID in pairs(attached) do
            if not items[itemID] then fail("attach-mismatch") end
        end
    end
    local subject, body = Compose.Build(order, job, batch, of, items, {
        recipe = api.RecipeName, item = api.ItemName,
    })
    if not subject then fail("compose", body) end
    if api.Price() > api.Money() then fail("money") end
    if not self:WaitUntil(function() return not api.IsCommandPending() end, 5) then fail("busy") end
    self:CheckStop()

    trace("send-mail to=%s order=%s kind=%s envelope=%s/%s", tostring(job.to), tostring(order.id),
        tostring(job.kind), tostring(batch), tostring(of))
    api.SendMail(job.to, subject, body)
    self:AwaitResult(items)
    trace("mail-left to=%s order=%s", tostring(job.to), tostring(order.id))
    self.progress = self.progress or { running = true, sent = 0, mails = {} }
    self.progress.sent = (self.progress.sent or 0) + 1
    -- Per l'esito in chat: le buste di uno stesso lavoro contano insieme.
    local mails = self.progress.mails
    if mails then
        local last = mails[#mails]
        if last and last.job == job then
            last.count = last.count + 1
        else
            mails[#mails + 1] = { job = job, kind = job.kind, to = job.to, orderId = order.id, count = 1 }
        end
    end
end

-- ---------------------------------------------------------------- eventi

local function profile()
    local db = Addon.db
    return db and db.profile and db.profile.orders or {}
end

function MailSend:RegisterOptional(event, handler)
    local ok = pcall(self.RegisterEvent, self, event, handler)
    return ok
end

function MailSend:OnEnable()
    self:RegisterOptional("MAIL_SHOW", "OnMailShow")
    self:RegisterOptional("MAIL_CLOSED", "OnMailClosed")
    for _, event in ipairs({ "MAIL_SEND_SUCCESS", "MAIL_SUCCESS", "MAIL_FAILED", "BAG_UPDATE_DELAYED",
            "SECURE_TRANSFER_CONFIRM_SEND_MAIL", "SECURE_TRANSFER_CANCEL" }) do
        self:RegisterOptional(event, "OnWaitEvent")
    end
end

function MailSend:OnMailShow()
    self.mailboxOpen = true
    self.mailSession = (self.mailSession or 0) + 1
    if not self.hookedHide and self.api.HookMailFrameHide then
        self.hookedHide = self.api.HookMailFrameHide(function() self:OnMailClosed() end)
    end
    -- Una coda ancora viva tiene il suo progress: azzerato, la busta che
    -- aspettava l'esito si rompeva su "progress" (27/12, cassetta riaperta).
    if not self.co then self.progress = nil end
    self:Changed()
    if profile().sendOnOpen and self:HasWork() then
        -- Un attimo: la cassetta si apre e la scheda di Blizzard (o quella di
        -- TSM) si sistema; partire nello stesso fotogramma la troverebbe a meta'.
        -- Zitta se non puo' partire (la cassetta sta dando i materiali, Open
        -- All): il bottone dice cosa aspetta, e finita la presa MailScan la
        -- rilancia. Con l'opzione accesa di base un "non posso" a ogni
        -- apertura sarebbe solo rumore.
        self:ScheduleTimer(function()
            if self.mailboxOpen and not self.co and self:CanStart() then self:SendAll() end
        end, 1)
    end
end

-- Da MAIL_CLOSED e dall'OnHide della finestra: puo' arrivare due volte.
function MailSend:OnMailClosed()
    if self.mailboxOpen then self.mailSession = (self.mailSession or 0) + 1 end
    self.mailboxOpen = false
    if self.co then
        self:Stop("closed")
    end
    self:Changed()
end
