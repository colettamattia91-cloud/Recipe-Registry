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
OrderStore.MAX_HISTORY = 30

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

local function copySet(set)
    local out = {}
    for itemID, on in pairs(type(set) == "table" and set or {}) do
        local id = tonumber(itemID)
        if id and on then out[id] = true end
    end
    return out
end

-- ---------------------------------------------------------------- memoria

local function sanitizeOrder(key, order)
    if type(order) ~= "table" or not Codec.IsValidId(order.id) then return nil end
    if order.side ~= States.OUT and order.side ~= States.IN then return nil end
    if not States.IsValid(order.side, order.status) then return nil end
    if type(order.lines) ~= "table" or #order.lines == 0 then return nil end
    order.key = key
    order.history = type(order.history) == "table" and order.history or {}
    order.materials = copyCounts(order.materials)
    order.crafterSupplies = copySet(order.crafterSupplies)
    return order
end

local function sanitizeJob(job, orders)
    if type(job) ~= "table" or not orders[job.orderKey] then return nil end
    if type(job.kind) ~= "string" or type(job.to) ~= "string" or job.to == "" then return nil end
    job.items = copyCounts(job.items)
    if type(job.envelopes) ~= "table" then job.envelopes = nil end
    return job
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
    self.db = db
    return db
end

function OrderStore:OnInitialize()
    self:Load()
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
        if not job.sent and not job.held then out[#out + 1] = job end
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
    if order.status ~= status then
        order.status = status
        if States.IsFinal(order.side, status) then order.closedAt = now() end
    end
    self:Note(order, what or States.Label(order.side, status))
    return true
end

-- ---------------------------------------------------------------- un ordine nuovo

-- spec: { crafter, lines = { { recipeKey, qty } }, materials = { [id] = n },
--         crafterSupplies = { [id] = true }, requestOnly = bool }
--
-- materials sono gli oggetti che mando io; quelli che mette l'artigiano stanno in
-- crafterSupplies e nel marcatore, non in busta. Con requestOnly parte prima la
-- sola richiesta, e i materiali restano in coda finche' non li rilascio.
function OrderStore:CreateOutgoing(spec, random)
    if type(spec) ~= "table" then return nil, "invalid-spec" end
    local crafter = type(spec.crafter) == "string" and spec.crafter or ""
    if crafter == "" then return nil, "no-crafter" end
    if crafter == playerKey() then return nil, "self" end

    local lines = {}
    for _, line in ipairs(spec.lines or {}) do
        local key, qty = tonumber(line.recipeKey), positiveInteger(line.qty)
        if key and key ~= 0 and key == floor(key) and qty > 0 then
            lines[#lines + 1] = { recipeKey = key, qty = qty }
        end
    end
    if #lines == 0 then return nil, "no-lines" end
    if #lines > OrderStore.MAX_LINES then return nil, "too-many-lines" end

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

    -- Il marcatore piu' lungo che questo ordine scrivera' deve stare in una busta,
    -- con dodici allegati e il testo per le persone sopra.
    local probe = Codec.Encode({
        orderId = id, kind = Codec.KIND_MATERIALS, lines = lines, batch = 9, of = 9,
        items = { [999999] = 9999, [999998] = 9999, [999997] = 9999, [999996] = 9999,
                  [999995] = 9999, [999994] = 9999, [999993] = 9999, [999992] = 9999,
                  [999991] = 9999, [999990] = 9999, [999989] = 9999, [999988] = 9999 },
        crafterSupplies = supplies, materials = Codec.MATERIALS_LATER,
    })
    if not probe or #probe > Codec.BODY_MAX - 120 then return nil, "too-long" end

    local key = "out:" .. id
    local order = {
        key = key, id = id, side = States.OUT,
        requester = playerKey(), crafter = crafter,
        lines = lines, materials = materials, crafterSupplies = supplies,
        requestOnly = spec.requestOnly and next(materials) ~= nil or false,
        status = States.INITIAL.out,
        createdAt = now(), updatedAt = now(),
        history = {},
    }
    db.orders[key] = order

    local function enqueue(kind, items, held)
        db.outbox[#db.outbox + 1] = {
            orderKey = key, kind = kind, to = crafter, items = items or {}, held = held or nil,
        }
    end
    if order.requestOnly then
        enqueue(Codec.KIND_REQUEST, nil)
        enqueue(Codec.KIND_MATERIALS, materials, true)
    elseif next(materials) then
        enqueue(Codec.KIND_MATERIALS, materials)
    else
        enqueue(Codec.KIND_REQUEST, nil)
    end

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
    if order.side ~= States.OUT then return end
    local pending, held = false, false
    for _, job in ipairs(self:JobsFor(order.key)) do
        if not job.sent then
            if job.held then held = true else pending = true end
        end
    end
    if pending then return end
    if held then
        self:SetStatus(order, "onhold", "Request sent, materials on hold")
    else
        self:SetStatus(order, "sent", "Everything sent to " .. tostring(order.crafter))
    end
end

-- Per un ordine "solo richiesta": i materiali partono alla prossima cassetta.
function OrderStore:ReleaseMaterials(orderKey)
    local order = self:GetOrder(orderKey)
    if not order then return false, "no-order" end
    local released = false
    for _, job in ipairs(self:JobsFor(orderKey)) do
        if job.held and not job.sent then
            job.held = nil
            released = true
        end
    end
    if not released then return false, "nothing-held" end
    order.requestOnly = false
    if order.status == "onhold" then
        self:SetStatus(order, "queued", "Materials released")
    else
        self:Note(order, "Materials released")
    end
    self:Changed("release")
    return true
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
    self:Changed("cancel")
    return true
end

function OrderStore:Close(orderKey, what)
    local order = self:GetOrder(orderKey)
    if not order then return false, "no-order" end
    local ok, reason = self:SetStatus(order, "closed", what or "Closed")
    if ok then self:Changed("close") end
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
