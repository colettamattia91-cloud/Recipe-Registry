local Addon = _G.RecipeRegistry
local OrderStore = Addon:NewModule("OrderStore", "AceEvent-3.0")
Addon.OrderStore = OrderStore

-- Gli ordini e la coda delle buste da spedire, in RecipeRegistryOrdersDB accanto
-- alla lista della spesa.
--
-- Ogni lato tiene la sua copia: chi ordina ha l'ordine "out", l'artigiano "in".
-- Le chiavi le separano anche quando due committenti scelgono lo stesso id corto:
-- "out:k3f9" per i miei, "in:<mittente>:k3f9" per quelli che ricevo.
--
-- La coda (outbox) contiene lavori, non buste: "i materiali dell'ordine k3f9 a
-- Tizio". Quante buste servono si sa solo alla cassetta, dalle pile che ci sono
-- in borsa (MailPlan); quando un lavoro parte, le sue buste vengono scritte qui,
-- cosi' se la cassetta si chiude a meta' si riprende dalla prossima.
local Codec = Addon.OrdersMailCodec
local States = Addon.OrderStates

local CHANGED_MESSAGE = "RR_ORDERS_CHANGED"
OrderStore.CHANGED_MESSAGE = CHANGED_MESSAGE
OrderStore.MAX_LINES = 8          -- ricette in un ordine: il marcatore deve stare in una busta
OrderStore.MAX_ASK_LINES = 40     -- in uno chiesto con Ask, che viaggia per sussurro
OrderStore.MAX_HISTORY = 30
-- Gli ordini chiusi o annullati che restano, sui due lati insieme: sono la
-- scheda History, in sola lettura (l'utente, 26/12: "massimo 50"). Quelli aperti
-- non si toccano mai.
OrderStore.MAX_CLOSED = 50
-- Un ordine ricevuto che esce dalla History lascia la sua chiave in db.gone per
-- piu' di quanto vive una busta (30 giorni): la busta svuotata resta in
-- cassetta, e a ogni apertura tornerebbe un ordine nuovo con "tutti i materiali
-- arrivati" (successo il 27/12 con gli ordini della notte, dopo che la memoria
-- era andata persa).
OrderStore.GONE_SECONDS = 31 * 24 * 3600

local floor = math.floor

local function now()
    return (_G.time and _G.time()) or os.time()
end

local function positiveInteger(value)
    local n = tonumber(value)
    if not n or n ~= n then return 0 end
    n = floor(n)
    return n > 0 and n or 0
end

local function copyCounts(items)
    local out = {}
    for itemID, count in pairs(type(items) == "table" and items or {}) do
        local id, n = tonumber(itemID), positiveInteger(count)
        if id and n > 0 then out[id] = n end
    end
    return out
end

local function addCounts(into, items)
    for itemID, count in pairs(items or {}) do
        into[itemID] = (into[itemID] or 0) + count
    end
end

local function copySet(set)
    local out = {}
    for itemID, on in pairs(type(set) == "table" and set or {}) do
        local id = tonumber(itemID)
        if id and on then out[id] = true end
    end
    return out
end

-- ---------------------------------------------------------------- memoria

-- I craft fatti per riga di una consegna in parte: tanti numeri quante le
-- righe, o nil.
local function doneList(value, count)
    if type(value) ~= "table" or #value ~= count or count == 0 then return nil end
    local out = {}
    for index = 1, count do
        local n = tonumber(value[index])
        if not n or n < 0 or n ~= math.floor(n) then return nil end
        out[index] = n
    end
    return out
end
OrderStore.DoneList = doneList

local function sanitizeOrder(key, order)
    if type(order) ~= "table" or not Codec.IsValidId(order.id) then return nil end
    if order.side ~= States.OUT and order.side ~= States.IN then return nil end
    if not States.IsValid(order.side, order.status) then return nil end
    if type(order.lines) ~= "table" or #order.lines == 0 then return nil end
    order.key = key
    order.history = type(order.history) == "table" and order.history or {}
    order.materials = copyCounts(order.materials)
    order.crafterSupplies = copySet(order.crafterSupplies)
    order.arrived = copyCounts(order.arrived)
    order.promised = copyCounts(order.promised)
    order.bring = copyCounts(order.bring)
    order.given = copyCounts(order.given)
    order.handed = copyCounts(order.handed)
    order.enchanted = copyCounts(order.enchanted)
    order.batches = type(order.batches) == "table" and order.batches or {}
    order.deliveries = type(order.deliveries) == "table" and order.deliveries or {}
    order.crafted = copyCounts(order.crafted)
    order.shipped = copyCounts(order.shipped)
    order.partial = doneList(order.partial, #order.lines)
    if type(order.bounced) ~= "table" then order.bounced = nil end
    if type(order.sentBack) ~= "table" then order.sentBack = nil end
    if not Codec.IsValidName(order.recipient) then order.recipient = nil end
    order.mode = order.mode == "trade" and "trade" or "mail"
    return order
end

local function sanitizeJob(job, orders)
    if type(job) ~= "table" or not orders[job.orderKey] then return nil end
    if type(job.kind) ~= "string" or type(job.to) ~= "string" or job.to == "" then return nil end
    job.items = copyCounts(job.items)
    if type(job.envelopes) ~= "table" then job.envelopes = nil end
    local order = orders[job.orderKey]
    job.done = doneList(job.done, order and #order.lines or 0)
    return job
end

-- Gli stati in cui un ordine e' finito ma non ancora chiuso: consegnato,
-- spedito, rimandato. Non resta niente da fare, quindi si chiudono da soli e
-- vanno nella History, che da closedFrom sa com'e' finito (l'utente, 27/12:
-- prima ci voleva Close a mano).
local ENDED = {
    out = { delivered = true, returned = true, declined = true },
    ["in"] = { shipped = true, returned = true, declined = true, withdrawn = true },
}

local function closeEnded(order)
    if not (ENDED[order.side] or {})[order.status] then return false end
    order.closedFrom = order.status
    order.status = "closed"
    order.closedAt = now()
    return true
end

function OrderStore:Load()
    local db = _G.RecipeRegistryOrdersDB
    if type(db) ~= "table" then
        db = {}
        _G.RecipeRegistryOrdersDB = db
    end
    db.schemaVersion = tonumber(db.schemaVersion) or 1
    local orders = {}
    for key, order in pairs(type(db.orders) == "table" and db.orders or {}) do
        local sane = sanitizeOrder(key, order)
        if sane then orders[key] = sane end
    end
    db.orders = orders
    local outbox = {}
    for _, job in ipairs(type(db.outbox) == "table" and db.outbox or {}) do
        local sane = sanitizeJob(job, orders)
        if sane then outbox[#outbox + 1] = sane end
    end
    db.outbox = outbox
    -- Gli ordini rimasti fermi su Delivered, Shipped o Returned prima che si
    -- chiudessero da soli.
    for _, order in pairs(orders) do
        if closeEnded(order) then order.closedAt = order.updatedAt or order.closedAt end
    end
    local gone = {}
    for key, at in pairs(type(db.gone) == "table" and db.gone or {}) do
        local t = tonumber(at)
        if type(key) == "string" and t and now() - t < OrderStore.GONE_SECONDS then gone[key] = t end
    end
    db.gone = gone
    OrderStore.PruneClosed(db)
    local characters = {}
    for key, info in pairs(type(db.characters) == "table" and db.characters or {}) do
        if Codec.IsValidName(key) and type(info) == "table" then
            characters[key] = { realm = tostring(info.realm or ""), faction = tostring(info.faction or ""),
                seenAt = tonumber(info.seenAt) or 0 }
        end
    end
    db.characters = characters
    self.db = db
    return db
end

-- I personaggi di questo account che hanno aperto il gioco con l'addon: il
-- salvataggio degli ordini e' dell'account, quindi ognuno lascia qui il suo
-- nome. Servono a scegliere a quale alt va il risultato di un ordine, senza
-- chiederlo a Syndicator o a TSM.
--
-- Su Forever GetRealmName da' "" quando l'addon parte e "PvE" poco dopo
-- (27/12): i due personaggi erano salvati con il reame vuoto, il menu li
-- cercava su "PvE" e non trovava nessun alt. Un vuoto non cancella quello che
-- si sapeva, e il personaggio si risegna all'ingresso nel mondo.
function OrderStore:NoteCharacter(key, realm, faction)
    if not Codec.IsValidName(key) then return end
    local db = self.db or self:Load()
    local old = db.characters[key] or {}
    realm, faction = tostring(realm or ""), tostring(faction or "")
    if realm == "" then realm = old.realm or "" end
    if faction == "" then faction = old.faction or "" end
    db.characters[key] = { realm = realm, faction = faction, seenAt = now() }
end

-- Vuoto vuol dire "non si sa", non un reame diverso.
local function sameOrUnknown(a, b)
    a, b = tostring(a or ""), tostring(b or "")
    return a == "" or b == "" or a == b
end

-- Gli altri personaggi dell'account sullo stesso reame e con la stessa fazione:
-- solo a loro arriva una busta.
function OrderStore:Alts(me, realm, faction)
    local out = {}
    for key, info in pairs((self.db or self:Load()).characters) do
        if key ~= me and sameOrUnknown(info.realm, realm) and sameOrUnknown(info.faction, faction) then
            out[#out + 1] = key
        end
    end
    table.sort(out)
    return out
end

function OrderStore:OnInitialize()
    self:Load()
end

function OrderStore:NoteSelf()
    local realm = _G.GetRealmName and _G.GetRealmName() or ""
    local faction = _G.UnitFactionGroup and _G.UnitFactionGroup("player") or ""
    local data = Addon.Data
    local me = data and data.GetPlayerKey and data:GetPlayerKey() or nil
    if me and me ~= "Unknown" then self:NoteCharacter(me, realm, faction) end
end

function OrderStore:OnEnable()
    self:NoteSelf()
    if self.RegisterEvent then pcall(self.RegisterEvent, self, "PLAYER_ENTERING_WORLD", "NoteSelf") end
end

function OrderStore:Changed(reason)
    if self.SendMessage then self:SendMessage(CHANGED_MESSAGE, reason) end
end

local function playerKey()
    local data = Addon.Data
    return data and data.GetPlayerKey and data:GetPlayerKey() or nil
end

-- ---------------------------------------------------------------- lettura

function OrderStore:GetOrder(key)
    return self.db and self.db.orders[key] or nil
end

-- Gli ordini di un lato, i piu' recenti per primi. openOnly lascia fuori chiusi
-- e annullati.
function OrderStore:List(side, openOnly)
    local out = {}
    for _, order in pairs(self.db and self.db.orders or {}) do
        if order.side == side and (not openOnly or States.IsOpen(side, order.status)) then
            out[#out + 1] = order
        end
    end
    table.sort(out, function(a, b)
        if (a.updatedAt or 0) ~= (b.updatedAt or 0) then return (a.updatedAt or 0) > (b.updatedAt or 0) end
        return a.key < b.key
    end)
    return out
end

-- Gli ordini finiti, dei due lati, gli ultimi chiusi per primi: la scheda History.
function OrderStore:History()
    local out = {}
    for _, order in pairs(self.db and self.db.orders or {}) do
        if States.IsFinal(order.side, order.status) then out[#out + 1] = order end
    end
    table.sort(out, function(a, b)
        local ta, tb = a.closedAt or a.updatedAt or 0, b.closedAt or b.updatedAt or 0
        if ta ~= tb then return ta > tb end
        return a.key < b.key
    end)
    return out
end

-- Oltre MAX_CLOSED, i finiti piu' vecchi se ne vanno, con i loro lavori gia'
-- partiti. Uno con una busta ancora in coda resta: la busta deve poter partire.
function OrderStore.PruneClosed(db)
    if type(db) ~= "table" or type(db.orders) ~= "table" then return 0 end
    local pending = {}
    for _, job in ipairs(db.outbox or {}) do
        if not job.sent then pending[job.orderKey] = true end
    end
    local finished = {}
    for key, order in pairs(db.orders) do
        if States.IsFinal(order.side, order.status) and not pending[key] then finished[#finished + 1] = order end
    end
    if #finished <= OrderStore.MAX_CLOSED then return 0 end
    table.sort(finished, function(a, b)
        local ta, tb = a.closedAt or a.updatedAt or 0, b.closedAt or b.updatedAt or 0
        if ta ~= tb then return ta > tb end
        return a.key < b.key
    end)
    local gone = {}
    db.gone = type(db.gone) == "table" and db.gone or {}
    for i = OrderStore.MAX_CLOSED + 1, #finished do
        local order = finished[i]
        gone[order.key] = true
        db.orders[order.key] = nil
        -- La busta e' arrivata prima che l'addon la leggesse: si conta da li'.
        if order.side == States.IN then db.gone[order.key] = order.createdAt or order.closedAt or now() end
    end
    local kept = {}
    for _, job in ipairs(db.outbox or {}) do
        if not gone[job.orderKey] then kept[#kept + 1] = job end
    end
    db.outbox = kept
    return #finished - OrderStore.MAX_CLOSED
end

function OrderStore:JobsFor(orderKey)
    local out = {}
    for _, job in ipairs(self.db and self.db.outbox or {}) do
        if job.orderKey == orderKey then out[#out + 1] = job end
    end
    return out
end

-- I lavori pronti a partire, nell'ordine in cui sono stati messi in coda.
function OrderStore:PendingJobs()
    local out = {}
    for _, job in ipairs(self.db and self.db.outbox or {}) do
        if not job.sent then out[#out + 1] = job end
    end
    return out
end

-- ---------------------------------------------------------------- storia e stato

function OrderStore:Note(order, what)
    local history = order.history
    history[#history + 1] = { at = now(), what = what }
    while #history > OrderStore.MAX_HISTORY do table.remove(history, 1) end
    order.updatedAt = now()
end

function OrderStore:SetStatus(order, status, what)
    local ok, reason = States.CanMove(order.side, order.status, status)
    if not ok then return false, reason end
    local final = order.status ~= status and States.IsFinal(order.side, status)
    if order.status ~= status then
        -- Da dove si e' chiuso dice com'e' finito: consegnato, rimandato,
        -- ricevuto a mano (la scheda History).
        if final then order.closedFrom = order.status end
        order.status = status
        if final then order.closedAt = now() end
    end
    self:Note(order, what or States.Label(order.side, status))
    if closeEnded(order) then final = true end
    if final and self.db then OrderStore.PruneClosed(self.db) end
    return true
end

-- Un ordine chiesto con Ask: l'altro lato deve sapere questa cosa. Resta scritta
-- finche' il suo addon non risponde di averla letta (OrderAsk), e vale l'ultima:
-- chi ha dato i materiali ha anche accettato.
function OrderStore:Tell(order, what)
    if not (order and order.ask) then return end
    order.tell, order.tellAt = what, now()
    local ask = Addon.OrderAsk
    if ask and ask.Send then ask:Send(order) end
end

-- ---------------------------------------------------------------- un ordine nuovo

-- spec: { crafter, lines = { { recipeKey, qty, part } }, materials = { [id] = n },
--         crafterSupplies = { [id] = true } }
-- part: un reagente che l'artigiano fa per le altre righe; non si consegna.
--
-- materials sono gli oggetti che mando io; quelli che mette l'artigiano stanno in
-- crafterSupplies e nel marcatore, non in busta. L'ordine parte in un giro solo:
-- la richiesta viaggia con i materiali, e da sola solo se non ce ne sono. Chi
-- vuole chiedere prima usa Request nella Craft list.
--
-- ask: un ordine chiesto con Ask (OrderAsk). Nasce "asked" e non mette niente
-- in coda: i materiali seguono la risposta, a mano o per posta. noMail: troppo
-- lungo per una busta, si puo' solo dare a mano.
function OrderStore:CreateOutgoing(spec, random)
    if type(spec) ~= "table" then return nil, "invalid-spec" end
    local crafter = type(spec.crafter) == "string" and spec.crafter or ""
    if crafter == "" then return nil, "no-crafter" end
    if crafter == playerKey() then return nil, "self" end

    local lines = {}
    for _, line in ipairs(spec.lines or {}) do
        local key, qty = tonumber(line.recipeKey), positiveInteger(line.qty)
        if key and key ~= 0 and key == floor(key) and qty > 0 then
            lines[#lines + 1] = { recipeKey = key, qty = qty, part = line.part == true or nil }
        end
    end
    if #lines == 0 then return nil, "no-lines" end
    local ask = spec.ask == true
    if #lines > (ask and OrderStore.MAX_ASK_LINES or OrderStore.MAX_LINES) then return nil, "too-many-lines" end

    local db = self.db or self:Load()
    local taken = {}
    for _, order in pairs(db.orders) do
        if order.side == States.OUT then taken[order.id] = true end
    end
    local id = Codec.NewId(taken, random)
    if not id then return nil, "no-id" end

    local materials = copyCounts(spec.materials)
    local supplies = copySet(spec.crafterSupplies)
    for itemID in pairs(supplies) do materials[itemID] = nil end

    -- A chi va il risultato: un alt, o nessuno di diverso da chi ordina.
    local recipient = spec.recipient
    if recipient == "" or recipient == playerKey() then recipient = nil end
    if recipient ~= nil and not Codec.IsValidName(recipient) then return nil, "invalid-recipient" end
    if recipient == crafter then return nil, "invalid-recipient" end
    local mode = spec.mode == "trade" and "trade" or "mail"

    -- Il marcatore piu' lungo che questo ordine scrivera' deve stare in una busta,
    -- con dodici allegati e il testo per le persone sopra.
    local probe = Codec.Encode({
        orderId = id, kind = Codec.KIND_MATERIALS, lines = lines, batch = 9, of = 9,
        items = { [999999] = 9999, [999998] = 9999, [999997] = 9999, [999996] = 9999,
                  [999995] = 9999, [999994] = 9999, [999993] = 9999, [999992] = 9999,
                  [999991] = 9999, [999990] = 9999, [999989] = 9999, [999988] = 9999 },
        crafterSupplies = supplies, recipient = recipient, mode = mode,
    })
    local mailable = probe ~= nil and #probe <= Codec.BODY_MAX - 120 and #lines <= OrderStore.MAX_LINES
    if not mailable and not ask then return nil, "too-long" end

    local key = "out:" .. id
    local order = {
        key = key, id = id, side = States.OUT,
        requester = playerKey(), crafter = crafter,
        lines = lines, materials = materials, crafterSupplies = supplies,
        recipient = recipient, mode = mode, crafted = {},
        status = ask and "asked" or States.INITIAL.out,
        ask = ask or nil, noMail = ask and not mailable or nil,
        createdAt = now(), updatedAt = now(),
        history = {}, deliveries = {},
    }
    db.orders[key] = order
    if ask then
        self:Note(order, "Requested from " .. crafter)
        self:Changed("ask")
        return order
    end

    db.outbox[#db.outbox + 1] = {
        orderKey = key, to = crafter,
        kind = next(materials) and Codec.KIND_MATERIALS or Codec.KIND_REQUEST, items = materials,
    }

    self:Note(order, "Order created")
    self:Changed("create")
    return order
end

-- ---------------------------------------------------------------- la coda

-- Quando un lavoro con oggetti sta per partire, le sue buste diventano note: da
-- qui in poi ogni busta porta n di N. envelopes: { { items } }.
function OrderStore:SetEnvelopes(job, envelopes)
    job.envelopes = {}
    for i, envelope in ipairs(envelopes or {}) do
        job.envelopes[i] = { items = copyCounts(envelope.items) }
    end
    self:Changed("plan")
end

-- La prossima busta del lavoro da spedire: il numero, e le sue voci. nil se sono
-- partite tutte.
function OrderStore:NextEnvelope(job)
    if not job.envelopes then return nil end
    for index, envelope in ipairs(job.envelopes) do
        if not envelope.sentAt then return index, envelope end
    end
    return nil
end

-- Dopo il MAIL_SUCCESS di una busta. index e' nil per un lavoro senza oggetti
-- (una richiesta). Quando il lavoro e' finito, l'ordine avanza.
function OrderStore:MarkSent(job, index)
    local order = self:GetOrder(job.orderKey)
    if index and job.envelopes and job.envelopes[index] then
        job.envelopes[index].sentAt = now()
        if order then
            self:Note(order, string.format("Envelope %d of %d sent to %s", index, #job.envelopes, job.to))
        end
        if self:NextEnvelope(job) then
            self:Changed("sent")
            return
        end
    end
    job.sent = true
    job.sentAt = now()
    if order then self:AdvanceAfterSending(order) end
    self:Changed("sent")
end

function OrderStore:AdvanceAfterSending(order)
    if order.side == States.IN then
        local shipped = {}
        for _, job in ipairs(self:JobsFor(order.key)) do
            if not job.sent then return end
            if job.kind == Codec.KIND_DELIVERY or job.kind == Codec.KIND_RETURN then addCounts(shipped, job.items) end
        end
        -- Quello che e' partito verso chi ha ordinato: i lavori se ne vanno con
        -- l'ordine chiuso (PruneOutbox), la History lo legge da qui.
        if next(shipped) then order.shipped = shipped end
        if order.status == "refused" then
            self:SetStatus(order, "returned", "Materials returned to " .. tostring(order.requester))
        elseif order.delivering and States.CanMove(order.side, order.status, "shipped") then
            order.delivering = nil
            self:SetStatus(order, "shipped", (order.partial and "Sent in part by mail to " or "Sent by mail to ")
                .. tostring(order.recipient or order.requester))
            self:Tell(order, "mailed")
        end
        return
    end
    for _, job in ipairs(self:JobsFor(order.key)) do
        if not job.sent then return end
    end
    self:SetStatus(order, "sent", "Everything sent to " .. tostring(order.crafter))
end

-- Il Send di una riga, alla cassetta: le righe pronte per un compagno
-- diventano ordini, uno per artigiano (Planner.GroupOrders), ed escono dalla
-- lista. Un
-- ordine che non sta in una busta si divide a meta' finche' ci sta. Le righe
-- che non sono pronte restano dove sono. Restituisce gli ordini creati e
-- quelli che non si sono potuti creare, { group, reason }. only: una riga
-- della lista (il suo Send); nil, tutte le righe pronte.
function OrderStore:QueueFromList(only)
    local list, Planner = Addon.ShoppingList, Addon.ShoppingPlanner
    local created, failed = {}, {}
    if not (list and Planner and list.ReadyOrderRows) then return created, failed end
    local function create(group)
        local order, reason = self:CreateOutgoing({
            crafter = group.crafter, lines = group.lines, materials = group.materials,
            crafterSupplies = group.supplies, mode = group.mode, recipient = group.recipient,
        })
        if order then
            created[#created + 1] = order
            local entries = {}
            for index, row in ipairs(group.rows) do entries[index] = row.entry end
            list:TakeRows(entries)
            return
        end
        if reason == "too-long" and #group.rows > 1 then
            local half = math.floor(#group.rows / 2)
            local parts = { {}, {} }
            for index, row in ipairs(group.rows) do
                local part = index <= half and parts[1] or parts[2]
                part[#part + 1] = row
            end
            for _, part in ipairs(parts) do
                for _, sub in ipairs(Planner.GroupOrders(part, OrderStore.MAX_LINES)) do create(sub) end
            end
            return
        end
        failed[#failed + 1] = { group = group, reason = reason }
    end
    for _, group in ipairs(Planner.GroupOrders(list:ReadyOrderRows(only), OrderStore.MAX_LINES)) do
        create(group)
    end
    return created, failed
end

-- Annullare si puo' finche' nessun oggetto e' partito: una busta con oggetti non
-- si richiama, e da li' in poi serve che l'artigiano rimandi indietro.
function OrderStore:CanCancel(order)
    if not order or order.side ~= States.OUT then return false, "not-mine" end
    if not States.CanMove(order.side, order.status, "cancelled") then return false, "not-allowed" end
    for _, job in ipairs(self:JobsFor(order.key)) do
        if next(job.items) then
            for _, envelope in ipairs(job.envelopes or {}) do
                if envelope.sentAt then return false, "items-sent" end
            end
        end
    end
    return true
end

function OrderStore:Cancel(orderKey)
    local order = self:GetOrder(orderKey)
    local ok, reason = self:CanCancel(order)
    if not ok then return false, reason end
    local kept = {}
    for _, job in ipairs(self.db.outbox) do
        if job.orderKey ~= orderKey or job.sent then kept[#kept + 1] = job end
    end
    self.db.outbox = kept
    self:SetStatus(order, "cancelled", "Cancelled")
    self:Tell(order, "withdrawn")
    -- L'ordine era nato da righe della lista: annullato, ci torna, con lo
    -- stesso artigiano, e si puo' cambiare o togliere da li'. Le righe di uno
    -- chiesto con Ask, finche' i materiali non partono, dalla lista non sono
    -- mai uscite: basta liberarle.
    local list = Addon.ShoppingList
    local kept = list and list.UnlinkAsk and list:UnlinkAsk(order.key) or 0
    if kept == 0 and list and list.ReturnOrder then list:ReturnOrder(order) end
    self:Changed("cancel")
    return true
end

function OrderStore:Close(orderKey, what)
    local order = self:GetOrder(orderKey)
    if not order then return false, "no-order" end
    local ok, reason = self:SetStatus(order, "closed", what or "Closed")
    if ok then
        self:Tell(order, "closed")
        self:Changed("close")
    end
    return ok, reason
end

-- I lavori partiti degli ordini chiusi non servono piu': la storia dell'ordine
-- dice gia' cosa e' partito e quando.
function OrderStore:PruneOutbox()
    local kept = {}
    for _, job in ipairs(self.db and self.db.outbox or {}) do
        local order = self:GetOrder(job.orderKey)
        if order and not (job.sent and States.IsFinal(order.side, order.status)) then
            kept[#kept + 1] = job
        end
    end
    self.db.outbox = kept
end

-- ---------------------------------------------------------------- la posta in arrivo

-- Due nomi per lo stesso personaggio? Le chiavi sono "Nome Cognome"; il mittente
-- di una busta potrebbe arrivare con il solo nome (da verificare in gioco), e
-- allora basta che coincida la prima parola.
function OrderStore.SameName(a, b)
    if type(a) ~= "string" or type(b) ~= "string" or a == "" or b == "" then return false end
    if a == b then return true end
    if a:find(" ", 1, true) and b:find(" ", 1, true) then return false end
    return a:match("^(%S+)") == b:match("^(%S+)")
end

-- Tutte le buste di materiali promesse sono arrivate, e tutte come promesso?
local function allMaterialsIn(order)
    local of = tonumber(order.of) or 0
    if of == 0 then return false end
    for n = 1, of do
        local batch = order.batches[n]
        if not batch then return false end
    end
    return order.warning == nil
end

-- Una busta d'ordine trovata in cassetta. mail: { sender (chiave del registro se
-- si e' potuta risolvere), marker (MailCodec.Decode), attachments (id -> n) }.
--
-- Ogni busta conta una volta sola: resta in cassetta finche' non la si svuota, e
-- ogni apertura la rilegge. Restituisce cosa e' cambiato, o nil se niente:
--   { what = "new-order" | "materials" | "request" | "delivered" | "returned"
--            | "mismatch", order, batch }
function OrderStore:RecordMail(mail)
    local marker = mail and mail.marker
    if type(marker) ~= "table" or type(mail.sender) ~= "string" or mail.sender == "" then return nil end
    if mail.returned then return self:RecordBounce(mail) end
    local db = self.db or self:Load()
    local kind = marker.kind
    local attachments = copyCounts(mail.attachments)

    if kind == Codec.KIND_REQUEST or kind == Codec.KIND_MATERIALS then
        local key = "in:" .. mail.sender .. ":" .. marker.orderId
        local order = db.orders[key]
        if order == nil and db.gone and db.gone[key] then return nil end
        local isNew = order == nil
        if isNew then
            local lines = {}
            for i, line in ipairs(marker.lines or {}) do
                lines[i] = { recipeKey = line.recipeKey, qty = line.qty, part = line.part }
            end
            order = {
                key = key, id = marker.orderId, side = States.IN,
                requester = mail.sender, crafter = playerKey(),
                lines = lines, crafterSupplies = copySet(marker.crafterSupplies),
                materials = {}, arrived = {}, promised = {}, batches = {}, deliveries = {},
                crafted = {}, recipient = marker.recipient,
                mode = marker.mode == "trade" and "trade" or "mail",
                of = 0,
                status = States.INITIAL["in"],
                createdAt = now(), updatedAt = now(), history = {},
            }
            db.orders[key] = order
            self:Note(order, "Order received from " .. mail.sender)
        end

        if kind == Codec.KIND_REQUEST then
            if order.requestSeen then return nil end
            order.requestSeen = true
            if not isNew then self:Note(order, "Request received") end
            self:Changed("mail")
            return { what = isNew and "new-order" or "request", order = order }
        end

        local n = marker.batch
        if order.batches[n] then return nil end
        order.of = math.max(tonumber(order.of) or 0, marker.of or 0)

        -- Gli allegati a confronto con l'elenco della busta. Che ne manchino non
        -- dice niente: Open All, o la mano del giocatore, puo' averli presi
        -- prima che l'addon leggesse la busta, e allora vale l'elenco. Che ce ne
        -- siano in piu', o di non promessi, non lo spiega nessun Open All.
        local same, diff = Codec.CompareItems(marker.items, attachments)
        local extra = false
        for _, delta in pairs(diff) do
            if delta > 0 then extra = true end
        end
        local counted = (same or extra) and attachments or copyCounts(marker.items)
        order.batches[n] = {
            promised = copyCounts(marker.items), arrived = counted,
            ok = not extra, checked = same, seenAt = now(),
        }
        addCounts(order.arrived, counted)
        addCounts(order.promised, marker.items)
        if same or extra then
            self:Note(order, string.format("Mail %d of %d with materials", n, order.of))
        else
            self:Note(order, string.format("Mail %d of %d already emptied: counted as its list says", n, order.of))
        end
        local result = { what = isNew and "new-order" or "materials", order = order, batch = n }
        if extra then
            order.warning = { batch = n, diff = diff }
            self:Note(order, string.format("Mail %d of %d held items it did not promise", n, order.of))
            result.what = "mismatch"
        elseif allMaterialsIn(order) and (order.status == "received" or order.status == "asked") then
            -- Chiesto con Ask e mai risposto, e i materiali sono qui: vale un si'.
            if order.status == "asked" then self:SetStatus(order, "received", "The materials came before the answer") end
            self:SetStatus(order, "materials", "All materials arrived")
        end
        self:Changed("mail")
        return result
    end

    if kind == Codec.KIND_DELIVERY or kind == Codec.KIND_RETURN then
        local order = db.orders["out:" .. marker.orderId]
        if not order or not OrderStore.SameName(order.crafter, mail.sender) then return nil end
        order.deliveries = order.deliveries or {}
        local n = marker.batch or 0
        if order.deliveries[n] then return nil end
        order.deliveries[n] = { kind = kind, items = attachments, seenAt = now() }
        if kind == Codec.KIND_DELIVERY and marker.done then
            order.partial = doneList(marker.done, #order.lines)
        end
        if kind == Codec.KIND_RETURN then
            -- Rifiutato: quello che non e' ancora partito (le ultime buste di
            -- un ordine diviso) non parte piu'.
            local kept = {}
            for _, job in ipairs(db.outbox) do
                if job.orderKey ~= order.key or job.sent then kept[#kept + 1] = job end
            end
            db.outbox = kept
        end
        local target = kind == Codec.KIND_DELIVERY and "delivered" or "returned"
        local complete = true
        for i = 1, marker.of or 0 do
            if not order.deliveries[i] then complete = false end
        end
        if complete and States.CanMove(order.side, order.status, target) then
            -- Chiesto con Ask, e l'artigiano ha fatto tutto senza dirlo in
            -- tempo: le righe non devono tornare da chiedere.
            if target == "delivered" and order.ask and Addon.OrderAsk then Addon.OrderAsk:TakeRows(order) end
            self:SetStatus(order, target, kind == Codec.KIND_RETURN and "Returned by the crafter"
                or (order.partial and "Delivered in part, with the unused materials" or "Delivered"))
        else
            self:Note(order, kind == Codec.KIND_DELIVERY and "Delivery mail arrived" or "Return mail arrived")
        end
        self:Changed("mail")
        return { what = target, order = order, batch = n }
    end
    return nil
end

-- ---------------------------------------------------------------- le buste che tornano

-- Un ordine ricevuto da un id e da chi ha mandato la busta: chi l'ha chiesto, o
-- l'alt a cui andava il risultato. Con un nome che non torna, l'unico con
-- quell'id.
local function findIncoming(db, orderId, sender)
    local only, count = nil, 0
    for _, order in pairs(db.orders) do
        if order.side == States.IN and order.id == orderId then
            if OrderStore.SameName(order.requester, sender) or OrderStore.SameName(order.recipient, sender) then
                return order
            end
            only, count = order, count + 1
        end
    end
    return count == 1 and only or nil
end

local function dropUnsent(db, orderKey)
    local kept = {}
    for _, job in ipairs(db.outbox) do
        if job.orderKey ~= orderKey or job.sent then kept[#kept + 1] = job end
    end
    db.outbox = kept
end

-- L'ordine mio a cui appartiene una busta tornata indietro (wasReturned): un
-- ordine che ho chiesto (richiesta, materiali) o uno che ho fatto (consegna,
-- restituzione). nil se non e' di un ordine che conosco.
function OrderStore:BouncedOrder(marker, sender)
    if type(marker) ~= "table" then return nil end
    local db = self.db or self:Load()
    local kind = marker.kind
    if kind == Codec.KIND_REQUEST or kind == Codec.KIND_MATERIALS then
        return db.orders["out:" .. tostring(marker.orderId)]
    elseif kind == Codec.KIND_DELIVERY or kind == Codec.KIND_RETURN then
        return findIncoming(db, marker.orderId, sender)
    end
    return nil
end

-- Una busta mia tornata indietro senza che nessuno ne prendesse gli oggetti:
-- dopo 30 giorni in una cassetta, o con Return, che Blizzard offre finche'
-- dentro c'e' qualcosa. Conta una volta sola, come le altre.
--   chiesto da me: l'artigiano non l'ha mai avuto, l'ordine e' tornato, e il
--     resto che doveva partire non parte piu';
--   fatto da me: il risultato (o i materiali rimandati) non e' stato preso, e
--     la storia lo dice. L'ordine resta chiuso: il pezzo e' di nuovo mio.
function OrderStore:RecordBounce(mail)
    local marker = mail.marker
    local order = self:BouncedOrder(marker, mail.sender)
    if not order then return nil end
    order.bounced = order.bounced or {}
    local slot = tostring(marker.kind) .. ":" .. tostring(marker.batch or 0)
    if order.bounced[slot] then return nil end
    order.bounced[slot] = now()
    if order.side == States.OUT then
        dropUnsent(self.db, order.key)
        if States.CanMove(order.side, order.status, "returned") then
            self:SetStatus(order, "returned", "Came back unopened")
        else
            self:Note(order, "A mail came back unopened")
        end
    elseif marker.kind == Codec.KIND_DELIVERY then
        self:Note(order, "The result came back unopened")
    else
        self:Note(order, "The materials sent back came back unopened")
    end
    self:Changed("mail")
    return { what = "bounced", order = order, kind = marker.kind, batch = marker.batch }
end

-- L'artigiano ha rimandato con Return una busta di materiali, senza prenderne
-- niente (Return c'e' solo finche' dentro c'e' qualcosa): e' un rifiuto. Se sono
-- tornate indietro tutte le buste dell'ordine, l'ordine si chiude come rifiutato
-- e rimandato; altrimenti una parte e' gia' in borsa, e lo dice la storia.
function OrderStore:RecordSentBack(mail)
    local marker = mail and mail.marker
    if type(marker) ~= "table" or type(mail.sender) ~= "string" then return nil end
    if marker.kind ~= Codec.KIND_REQUEST and marker.kind ~= Codec.KIND_MATERIALS then return nil end
    local db = self.db or self:Load()
    local order = db.orders["in:" .. mail.sender .. ":" .. tostring(marker.orderId)]
    if not order then return nil end
    order.sentBack = order.sentBack or {}
    local n = marker.batch or 0
    if order.sentBack[n] then return nil end
    order.sentBack[n] = now()
    local all = true
    for i = 1, tonumber(order.of) or 0 do
        if not order.sentBack[i] then all = false end
    end
    if all and self:CanRefuse(order) then
        dropUnsent(db, order.key)
        order.delivering = nil
        self:SetStatus(order, "refused", "Sent back from the mailbox")
        self:SetStatus(order, "returned", "Sent back from the mailbox")
    else
        self:Note(order, string.format("Mail %d sent back from the mailbox", n))
    end
    self:Changed("mail")
    return { what = "sent-back", order = order, batch = n }
end

-- L'artigiano lo vede lo stesso: i materiali arrivati diversi da come promessi
-- non fermano niente per sempre, si va avanti a mano.
function OrderStore:AcceptMaterials(orderKey)
    local order = self:GetOrder(orderKey)
    if not order or order.side ~= States.IN then return false, "no-order" end
    order.warning = nil
    if order.status == "received" then
        self:SetStatus(order, "materials", "Materials accepted as they are")
    else
        self:Note(order, "Materials accepted as they are")
    end
    self:Changed("accept")
    return true
end

-- Si rifiuta finche' non si e' craftato niente: dopo, i materiali da
-- rimandare sono diventati i pezzi fatti. Restituisce true, o false e il
-- motivo ("crafted", o quelli di OrderStates).
function OrderStore:CanRefuse(order)
    if not order or order.side ~= States.IN then return false, "no-order" end
    local ok, reason = States.CanMove(order.side, order.status, "refused")
    if not ok then return false, reason end
    for _, count in pairs(order.crafted or {}) do
        if count > 0 then return false, "crafted" end
    end
    return true
end

-- Rifiuta e rimanda quello che e' arrivato. Con niente arrivato parte lo stesso
-- una busta di solo testo: chi ha ordinato deve saperlo.
function OrderStore:Refuse(orderKey)
    local order = self:GetOrder(orderKey)
    local ok, reason = self:CanRefuse(order)
    if not ok then return false, reason end
    self:SetStatus(order, "refused", "Refused")
    local db = self.db
    -- Una consegna ancora in coda non parte piu': si rimanda indietro e basta.
    local kept = {}
    for _, job in ipairs(db.outbox) do
        if job.orderKey ~= order.key or job.sent or job.kind ~= Codec.KIND_DELIVERY then kept[#kept + 1] = job end
    end
    db.outbox = kept
    order.delivering = nil
    db.outbox[#db.outbox + 1] = {
        orderKey = order.key, kind = Codec.KIND_RETURN, to = order.requester, items = copyCounts(order.arrived),
    }
    self:Changed("refuse")
    return true
end


-- ---------------------------------------------------------------- il lavoro

-- Gli stati in cui l'artigiano ci sta ancora lavorando: si conta, si consegna.
local WORKING = { received = true, materials = true, crafting = true }
OrderStore.WORKING = WORKING

-- Quanti craft di una ricetta mancano ancora a un ordine ricevuto.
function OrderStore:Remaining(order, recipeKey)
    recipeKey = tonumber(recipeKey)
    local wanted = 0
    for _, line in ipairs(order and order.lines or {}) do
        if line.recipeKey == recipeKey then wanted = wanted + line.qty end
    end
    return math.max(0, wanted - ((order and order.crafted or {})[recipeKey] or 0))
end

-- Tutto quello che l'ordine chiede e' stato fatto.
function OrderStore:AllCrafted(order)
    for _, line in ipairs(order and order.lines or {}) do
        if self:Remaining(order, line.recipeKey) > 0 then return false end
    end
    return true
end

-- Un craft fatto per un ordine ricevuto. La storia segna solo quando una
-- ricetta e' finita, non ogni pezzo: ne tiene trenta righe.
function OrderStore:RecordCraft(orderKey, recipeKey, count)
    local order = self:GetOrder(orderKey)
    recipeKey, count = tonumber(recipeKey), positiveInteger(count == nil and 1 or count)
    if not order or order.side ~= States.IN or not recipeKey or count == 0 then return false end
    if not WORKING[order.status] then return false end
    local before = self:Remaining(order, recipeKey)
    order.crafted = order.crafted or {}
    order.crafted[recipeKey] = (order.crafted[recipeKey] or 0) + count
    if order.status == "received" or order.status == "materials" then
        self:SetStatus(order, "crafting", "Crafting started")
        self:Tell(order, "crafting")
    else
        order.updatedAt = now()
    end
    if before > 0 and self:Remaining(order, recipeKey) == 0 then
        self:Note(order, self:AllCrafted(order) and "Everything crafted" or "One recipe crafted")
    end
    self:Changed("craft")
    return true
end

-- Consegna per posta: items sono i pezzi da spedire (id -> n), li conta chi
-- chiama, che sa cosa produce ogni ricetta. La busta va all'alt scelto da chi
-- ha ordinato, se ce n'e' uno. done, per una consegna in parte: i craft fatti
-- per riga (Crafting:PartialDelivery), e items ha anche i materiali che tornano.
function OrderStore:Deliver(orderKey, items, done)
    local order = self:GetOrder(orderKey)
    if not order or order.side ~= States.IN then return false, "no-order" end
    if order.mode == "trade" then return false, "trade" end
    if not WORKING[order.status] then return false, "not-allowed" end
    items = copyCounts(items)
    if not next(items) then return false, "nothing" end
    for _, job in ipairs(self:JobsFor(order.key)) do
        if job.kind == Codec.KIND_DELIVERY and not job.sent then return false, "queued" end
    end
    done = doneList(done, #order.lines)
    local db = self.db
    db.outbox[#db.outbox + 1] = {
        orderKey = order.key, kind = Codec.KIND_DELIVERY, to = order.recipient or order.requester, items = items,
        done = done,
    }
    order.delivering = true
    order.partial = done
    self:Note(order, done and "Partial delivery queued, with the unused materials" or "Delivery queued")
    self:Changed("deliver")
    return true
end

-- Una parte del risultato, data in uno scambio andato a buon fine (TradeFill):
-- items, id -> n. Quello che e' gia' dato non si da' e non si spedisce piu'
-- (Crafting:TradePieces, DeliveryItems).
function OrderStore:AddHanded(order, items)
    order.handed = order.handed or {}
    addCounts(order.handed, items)
    order.updatedAt = now()
    self:Changed("handed")
end

-- Consegnato a mano, con uno scambio: niente posta. Lo dice l'artigiano, o lo
-- scambio in cui ha dato tutto (TradeFill:Finish).
function OrderStore:HandOver(orderKey)
    local order = self:GetOrder(orderKey)
    if not order or order.side ~= States.IN then return false, "no-order" end
    if not WORKING[order.status] then return false, "not-allowed" end
    order.handedOver = true
    self:SetStatus(order, "shipped", "Handed over in a trade")
    self:Tell(order, "shipped")
    self:Changed("handover")
    return true
end

-- ---------------------------------------------------------------- il promemoria

-- Cosa resta da fare su un ordine ricevuto, o nil se niente: "answer" (chiesto
-- con Ask, aspetta un si' o un no), "check" (una
-- busta portava altro), "send" (una busta aspetta Send), "deliver" (tutto
-- fatto, da consegnare), "materials" (mancano buste di materiali), "craft".
function OrderStore:PendingKind(order)
    if not order or order.side ~= States.IN then return nil end
    local unsent = false
    for _, job in ipairs(self:JobsFor(order.key)) do
        if not job.sent then unsent = true end
    end
    if order.status == "asked" then return "answer" end
    if order.status == "refused" then return unsent and "send" or nil end
    if not WORKING[order.status] then return nil end
    if order.warning then return "check" end
    if order.delivering and unsent then return "send" end
    if self:AllCrafted(order) then return "deliver" end
    if order.status == "received" and (tonumber(order.of) or 0) > 0 and not allMaterialsIn(order) then
        return "materials"
    end
    if order.status == "received" and order.ask and next(order.bring or {}) then return "materials" end
    return "craft"
end

-- Gli ordini ricevuti ancora da seguire, per il promemoria al login e il
-- numero sul bottone della Craft list (l'utente, 27/12: "altrimenti
-- l'artigiano non si accorge o non ricorda che ha roba da fare"). Il
-- salvataggio e' dell'account: i miei si contano per tipo, quelli degli altri
-- miei personaggi per nome.
--   { mine = n, kinds = { craft = n, ... }, requesters = { nomi },
--     others = { { crafter, count } } }
function OrderStore:PendingWork()
    local me = playerKey()
    local out = { mine = 0, kinds = {}, requesters = {}, others = {} }
    local seen, otherCount = {}, {}
    for _, order in ipairs(self:List(States.IN, true)) do
        local kind = self:PendingKind(order)
        if kind then
            local crafter = order.crafter
            if crafter == nil or crafter == me then
                out.mine = out.mine + 1
                out.kinds[kind] = (out.kinds[kind] or 0) + 1
                if order.requester and not seen[order.requester] then
                    seen[order.requester] = true
                    out.requesters[#out.requesters + 1] = order.requester
                end
            else
                otherCount[crafter] = (otherCount[crafter] or 0) + 1
            end
        end
    end
    table.sort(out.requesters)
    for crafter, count in pairs(otherCount) do out.others[#out.others + 1] = { crafter = crafter, count = count } end
    table.sort(out.others, function(a, b) return a.crafter < b.crafter end)
    return out
end
