local Addon = _G.RecipeRegistry

-- Ask: un ordine chiesto con un sussurro dell'addon invece che con una busta. Sullo
-- schermo si chiama Request, nella Craft list: "Ask" e' il bottone della scheda
-- della ricetta, che sussurra una domanda e non fa nessun ordine (29/12).
--
-- Nato per gli incantamenti: il risultato non viaggia per posta, i due si
-- devono comunque incontrare, e per incontrarsi sono online. Dal 29/12 vale per
-- ogni craft: prima si chiede, poi si raccolgono i materiali, e materiali e
-- risultato vanno a mano (Orders/TradeFill.lua) o per posta, come capita. Un
-- Ask solo chiede tutte le righe di quell'artigiano (l'utente, 28/12: "non
-- posso fare un ordine bulk di N enchant senza dover whispare di continuo").
--
-- Partono due cose: una riga di chat, per la persona, e l'ordine, per l'addon.
-- Chi non ha l'addon legge la chat e basta, e la riga lo dice.
--
-- I messaggi, sul prefisso di questo file:
--   ask   { id, l = righe, m = materiali che porto, p = quelli che mette lui,
--           d = "t" se si consegna solo a mano, r = l'alt a cui spedire }
--   tell  { id, s = "received" | "declined" | "crafting" | "shipped"
--                 | "mailed"                                             (lui)
--                 | "gave" | "given" | "withdrawn" | "closed" }         (io)
--         gave: ho dato una parte dei materiali, g = quanto finora
--         mailed: il risultato e' partito per posta, shipped: dato a mano
--   ack   { id, s = quello che ho letto }
-- f e' il lato di chi manda. Ogni ordine ha al piu' una cosa da dire
-- (order.tell), l'ultima: resta scritta finche' non torna l'ack, e si riprova
-- quando l'altro e' online. Cosi' un reload, o un sussurro perso, non lasciano
-- i due lati a raccontare due storie. Ricevere due volte la stessa cosa non fa
-- niente.
--
-- Fuori dal sync delle ricette: un prefisso suo, e nessuna pausa in istanza,
-- perche' chiedere un incantamento in un dungeon e' normale. Del sync usa solo
-- la coda dei sussurri, che distanzia i pezzi (Sync:SendWhisper): il server di
-- Forever scarta quelli a raffica.
local OrderAsk = Addon:NewModule("OrderAsk", "AceEvent-3.0", "AceTimer-3.0", "AceComm-3.0")
Addon.OrderAsk = OrderAsk

local Codec = Addon.OrdersMailCodec
local States = Addon.OrderStates

-- La build dev e quella pubblicata non si parlano, come nel sync.
local PREFIX = Addon.BUILD_CHANNEL == "dev" and "RRDEVASK" or "RRASK"
OrderAsk.PREFIX = PREFIX
-- Cosa e' successo a un ordine, per chi avvisa (UI/OrderAlert.lua): { what, order }.
local EVENT_MESSAGE = "RR_ORDER_ASK"
OrderAsk.EVENT_MESSAGE = EVENT_MESSAGE

OrderAsk.SILENT_SECONDS = 30            -- senza ack: di la' l'addon non c'e', o non questo
OrderAsk.RETRY_SECONDS = 30
OrderAsk.MAX_TRIES = 3                  -- per ogni volta che l'altro e' online
OrderAsk.GIVE_UP_SECONDS = 7 * 24 * 3600
OrderAsk.MAX_OPEN_PER_SENDER = 5        -- richieste senza risposta dallo stesso compagno
OrderAsk.CHAT_MAX = 255
local MAX_QTY = 999

local floor = math.floor

local function store() return Addon.OrderStore end
local function shopping() return Addon.ShoppingList end

local function now()
    return (_G.time and _G.time()) or os.time()
end

local function trace(fmt, ...)
    if Addon.Tracef then Addon:Tracef("orders", fmt, ...) end
end

-- ---------------------------------------------------------------- il gioco

local function defaultApi()
    local api = {}
    function api.PlayerKey()
        local data = Addon.Data
        return data and data.GetPlayerKey and data:GetPlayerKey() or nil
    end
    function api.MemberKey(name)
        local data = Addon.Data
        return data and data.MemberKeyFromFullName and data:MemberKeyFromFullName(name) or name
    end
    function api.Online(memberKey)
        local data = Addon.Data
        return data and data.IsMemberOnline and data:IsMemberOnline(memberKey) or false
    end
    -- Solo dalla gilda: un estraneo non apre finestre a nessuno.
    function api.InGuild(memberKey)
        local data = Addon.Data
        if not data then return false end
        if data.GetGuildMemberMeta and data:GetGuildMemberMeta(memberKey) then return true end
        return data.GetMember and data:GetMember(memberKey) ~= nil or false
    end
    function api.Send(memberKey, payload)
        local sync = Addon.Sync
        if not (sync and sync.EncodeWirePayload and sync.SendWhisper) then return false end
        local text = sync:EncodeWirePayload(payload)
        if not text then return false end
        sync:SendWhisper(PREFIX, text, Addon.Data:GetMemberKeyName(memberKey), "ALERT")
        return true
    end
    function api.Decode(text)
        local sync = Addon.Sync
        return sync and sync.DecodeWirePayload and sync:DecodeWirePayload(text) or nil
    end
    function api.Chat(memberKey, text)
        local send = _G.SendChatMessage or (_G.C_ChatInfo and _G.C_ChatInfo.SendChatMessage)
        if send then pcall(send, text, "WHISPER", nil, Addon.Data:GetMemberKeyName(memberKey)) end
    end
    -- Il link di una ricetta, per la chat; il nome se il client non lo sa fare.
    function api.RecipeLink(recipeKey)
        local data = Addon.Data
        if not (data and data.GetRecipeDisplayInfo) then return nil end
        local ok, info = pcall(data.GetRecipeDisplayInfo, data, recipeKey)
        if not (ok and type(info) == "table") then return nil end
        local link = info.spellID and Addon.Compat and Addon.Compat.GetSpellLink
            and Addon.Compat.GetSpellLink(info.spellID)
        return link or info.label
    end
    return api
end

function OrderAsk:Api()
    if not self.api then self.api = defaultApi() end
    return self.api
end

function OrderAsk:SetApi(api) self.api = api end

function OrderAsk:Announce(what, order)
    if self.SendMessage then self:SendMessage(EVENT_MESSAGE, what, order) end
end

-- ---------------------------------------------------------------- la riga di chat

-- Una riga sola per tutta la richiesta, entro i 255 byte della chat: i primi
-- craft per nome e quanti altri. L'elenco intero e' nell'ordine.
function OrderAsk:ChatText(lines)
    local api = self:Api()
    local wanted = {}
    for _, line in ipairs(lines) do
        if not line.part then wanted[#wanted + 1] = line end
    end
    local function name(line)
        local link = tostring(api.RecipeLink(line.recipeKey) or "this craft")
        return line.qty > 1 and (line.qty .. "x " .. link) or link
    end
    if #wanted == 1 then
        return string.format("Hi! Could you craft %s for me when you have time? Thanks!", name(wanted[1]))
    end
    local head, tail = "Hi! Could you do these for me when you have time? ", ". Thanks!"
    local text = ""
    for index, line in ipairs(wanted) do
        local piece = (index > 1 and ", " or "") .. name(line)
        local left = #wanted - index
        local more = left > 0 and string.format(" and %d more", left) or ""
        if #head + #text + #piece + #more + #tail > OrderAsk.CHAT_MAX then
            local rest = #wanted - index + 1
            return head .. (text == "" and string.format("%d crafts", rest) or (text .. string.format(" and %d more", rest)))
                .. tail
        end
        text = text .. piece
    end
    return head .. text .. tail
end

-- ---------------------------------------------------------------- chi chiede

-- Chiede a un artigiano tutte le righe che si possono chiedere, in una volta.
-- Restituisce gli ordini creati (uno, salvo liste oltre MAX_ASK_LINES), o nil e
-- il motivo: "nothing", "offline", o quelli di CreateOutgoing.
function OrderAsk:Ask(crafter)
    local S, SL, Planner = store(), shopping(), Addon.ShoppingPlanner
    if not (S and SL and Planner) then return nil, "nothing" end
    local rows = SL:AskRows(crafter)
    if #rows == 0 then return nil, "nothing" end
    if not self:Api().Online(crafter) then return nil, "offline" end
    local created, lines, reason = {}, {}, nil
    for _, group in ipairs(Planner.GroupOrders(rows, S.MAX_ASK_LINES)) do
        -- Con un incantamento in mezzo ci si incontra comunque: tutto a mano.
        local mode = "mail"
        for _, row in ipairs(group.rows) do
            if row.inPerson then mode = "trade" end
        end
        local order, why = S:CreateOutgoing({ crafter = crafter, lines = group.lines, materials = group.materials,
            crafterSupplies = group.supplies, recipient = group.recipient, mode = mode, ask = true })
        if order then
            created[#created + 1] = order
            for _, row in ipairs(group.rows) do row.entry.asked = order.key end
            for _, line in ipairs(order.lines) do lines[#lines + 1] = line end
            S:Tell(order, "ask")
        else
            reason = why
        end
    end
    if #created == 0 then return nil, reason or "nothing" end
    self:Api().Chat(crafter, self:ChatText(lines))
    SL:Changed("asked")
    -- Passato il tempo di una risposta, le righe dicono che l'addon tace.
    if self.ScheduleTimer then
        self:ScheduleTimer(function() store():Changed("ask-silent") end, OrderAsk.SILENT_SECONDS + 1)
    end
    return created
end

-- Chiesto da un po' e l'addon dell'altro non ha detto di averlo letto: non ce
-- l'ha, o ha una versione di prima. Resta la chat, e le righe vanno avanti a mano.
function OrderAsk:IsSilent(order)
    return order ~= nil and order.side == States.OUT and order.status == "asked" and not order.heard
        and now() - (tonumber(order.createdAt) or 0) >= OrderAsk.SILENT_SECONDS
end

-- Si puo' passare ai materiali: ha detto di si', o non puo' dirlo dall'addon.
function OrderAsk:CanProceed(order)
    return order ~= nil and order.side == States.OUT and (order.status == "accepted" or self:IsSilent(order))
end

-- I materiali partono: le righe escono dalla lista, e in My list resta l'ordine.
local function takeRows(order)
    local SL = shopping()
    if SL and SL.AskedRows then SL:TakeRows(SL:AskedRows(order.key)) end
end

function OrderAsk:TakeRows(order) takeRows(order) end

local function handOver(order)
    local S = store()
    S:SetStatus(order, "sent", "Materials handed over")
    takeRows(order)
    S:Tell(order, "given")
    S:Changed("given")
end

-- "Given": dati a mano, e lo dice il giocatore. Di solito non serve: lo scambio
-- lo riempie e lo conta Orders/TradeFill.lua.
function OrderAsk:Given(orderKey)
    local order = store():GetOrder(orderKey)
    if not self:CanProceed(order) then return false, "not-allowed" end
    handOver(order)
    return true
end

-- I materiali di un ordine ancora da dare: uno scambio ne porta sei pile, e un
-- ordine di tanti enchant ne chiede piu' d'uno.
function OrderAsk:Owed(order)
    local out = {}
    for itemID, count in pairs(order and order.materials or {}) do
        local left = count - ((order.given or {})[itemID] or 0)
        if left > 0 then out[itemID] = left end
    end
    return out
end

-- Dati in uno scambio andato a buon fine: items, id -> quantita'. Restituisce
-- "all" se non resta niente da dare, "part" se resta qualcosa, nil se di quegli
-- oggetti l'ordine non ne aspettava.
function OrderAsk:AddGiven(order, items)
    local owed, took = self:Owed(order), {}
    order.given = order.given or {}
    for itemID, count in pairs(items or {}) do
        local n = math.min(count, owed[itemID] or 0)
        if n > 0 then
            order.given[itemID] = (order.given[itemID] or 0) + n
            took[itemID] = n
        end
    end
    if not next(took) then return nil end
    if not next(self:Owed(order)) then
        handOver(order)
        return "all"
    end
    local S = store()
    S:Note(order, "Part of the materials handed over")
    S:Tell(order, "gave")
    -- La lista chiede di meno: ShoppingList:OrderPlan toglie quello che e' dato.
    shopping():Changed("given")
    S:Changed("given")
    return "part"
end

-- Le righe chieste con un ordine hanno tutto in borsa? Se no, anche cosa manca.
-- Le borse si dividono fra tutte le righe della lista, come per un Send.
function OrderAsk:RowsReady(order)
    local rows, ready, missing = 0, true, {}
    for _, state in ipairs(shopping():RowStates()) do
        if state.entry.asked == order.key then
            rows = rows + 1
            if not state.ready then ready = false end
            for itemID, count in pairs(state.missing or {}) do missing[itemID] = (missing[itemID] or 0) + count end
        end
    end
    return rows > 0 and ready, missing
end

-- I materiali si possono anche spedire: una busta ne porta dodici pile, e non
-- serve incontrarsi due volte. Restituisce true se ci sono tutti in borsa.
function OrderAsk:CanMail(order)
    if not self:CanProceed(order) or order.noMail or not next(self:Owed(order)) then return false end
    return (self:RowsReady(order))
end

-- Mette in coda la busta dei materiali di un ordine gia' chiesto. Per
-- l'artigiano e' lo stesso ordine: la chiave e' chi manda e l'id.
function OrderAsk:QueueMaterials(orderKey)
    local S = store()
    local order = S:GetOrder(orderKey)
    if not self:CanMail(order) then return false, "not-ready" end
    local items = self:Owed(order)
    S.db.outbox[#S.db.outbox + 1] = { orderKey = order.key, to = order.crafter, kind = Codec.KIND_MATERIALS,
        items = items }
    S:SetStatus(order, "queued", "Materials going by mail")
    takeRows(order)
    S:Changed("queue")
    return true
end

-- Gli ordini chiesti i cui materiali potrebbero partire adesso: alla cassetta
-- la finestra si apre anche per loro.
function OrderAsk:Mailable()
    local out = {}
    for _, order in ipairs(store():List(States.OUT, true)) do
        if order.ask and self:CanMail(order) then out[#out + 1] = order end
    end
    return out
end

-- ---------------------------------------------------------------- chi crafta

-- Accept o Decline. Decline vale anche dopo un Accept, finche' i materiali non
-- sono arrivati; con quelli in mano c'e' Refuse, che li rimanda.
function OrderAsk:Answer(orderKey, accept)
    local S = store()
    local order = S:GetOrder(orderKey)
    if not order or order.side ~= States.IN or not order.ask then return false, "no-order" end
    if accept then
        if order.status ~= "asked" then return false, "not-allowed" end
        S:SetStatus(order, "received", "Accepted")
        S:Tell(order, "received")
    else
        if not self:CanDecline(order) then return false, "not-allowed" end
        S:SetStatus(order, "declined", "Declined")
        S:Tell(order, "declined")
    end
    S:Changed("answer")
    return true
end

function OrderAsk:CanDecline(order)
    return order ~= nil and order.side == States.IN and order.ask == true
        and (order.status == "asked" or order.status == "received") and next(order.arrived or {}) == nil
end

-- Le richieste ancora senza risposta, la piu' vecchia per prima.
function OrderAsk:Waiting()
    local out = {}
    local me = self:Api().PlayerKey()
    for _, order in ipairs(store():List(States.IN, true)) do
        if order.status == "asked" and (order.crafter == nil or order.crafter == me) then out[#out + 1] = order end
    end
    table.sort(out, function(a, b)
        if (a.createdAt or 0) ~= (b.createdAt or 0) then return (a.createdAt or 0) < (b.createdAt or 0) end
        return a.key < b.key
    end)
    return out
end

-- ---------------------------------------------------------------- spedire

local function otherSide(order)
    return order.side == States.OUT and order.crafter or order.requester
end

local function wireLines(order)
    local out = {}
    for i, line in ipairs(order.lines) do out[i] = { line.recipeKey, line.qty, line.part and 1 or nil } end
    return out
end

local function wireSet(set)
    local out = {}
    for itemID in pairs(set or {}) do out[#out + 1] = itemID end
    table.sort(out)
    return out
end

local function payloadFor(order)
    local payload = { v = 1, k = "tell", f = order.side, id = order.id, s = order.tell }
    -- "given" porta anche l'ordine: se la richiesta non era mai arrivata,
    -- l'artigiano lo trova comunque.
    if order.tell == "ask" or order.tell == "given" or order.tell == "gave" then
        payload.l, payload.p = wireLines(order), wireSet(order.crafterSupplies)
        payload.d, payload.r = order.mode == "trade" and "t" or nil, order.recipient
        payload.m = {}
        for itemID, count in pairs(order.materials or {}) do payload.m[#payload.m + 1] = { itemID, count } end
        if order.tell == "ask" then payload.k = "ask" end
        if order.tell == "gave" then
            payload.g = {}
            for itemID, count in pairs(order.given or {}) do payload.g[#payload.g + 1] = { itemID, count } end
        end
    end
    return payload
end

-- Manda quello che l'ordine ha da dire, se l'altro e' online. Il resto lo fa Pump.
function OrderAsk:Send(order)
    if not (order and order.ask and order.tell) then return false end
    local to = otherSide(order)
    if type(to) ~= "string" or not self:Api().Online(to) then return false end
    self.tries = self.tries or {}
    self.tries[order.key] = (self.tries[order.key] or 0) + 1
    trace("ask-send order=%s what=%s to=%s try=%d", tostring(order.id), tostring(order.tell), to,
        self.tries[order.key])
    return self:Api().Send(to, payloadFor(order))
end

-- Ogni tanto: quello che l'altro non ha ancora letto si rimanda, poche volte
-- per ogni volta che e' online, e dopo una settimana si lascia perdere.
function OrderAsk:Pump()
    local db = store() and store().db
    if not db then return end
    self.tries = self.tries or {}
    for _, order in pairs(db.orders) do
        if order.ask and order.tell then
            -- L'archivio e' dell'account: parla solo il personaggio dell'ordine.
            local mine = order.side == States.OUT and order.requester or order.crafter
            if now() - (tonumber(order.tellAt) or 0) > OrderAsk.GIVE_UP_SECONDS then
                order.tell, order.tellAt = nil, nil
            elseif mine == self:Api().PlayerKey() then
                if not self:Api().Online(otherSide(order)) then
                    self.tries[order.key] = nil
                elseif (self.tries[order.key] or 0) < OrderAsk.MAX_TRIES then
                    self:Send(order)
                end
            end
        end
    end
end

-- ---------------------------------------------------------------- ricevere

local function integer(value, low, high)
    local n = tonumber(value)
    if not n or n ~= n or n ~= floor(n) or n < low or n > high then return nil end
    return n
end

-- Quello che arriva dal filo non e' fidato: o ha la forma giusta, o niente.
local function readOrder(payload)
    if type(payload.l) ~= "table" or #payload.l == 0 or #payload.l > store().MAX_ASK_LINES then return nil end
    local lines = {}
    for i, line in ipairs(payload.l) do
        local key = type(line) == "table" and integer(line[1], -2 ^ 31, 2 ^ 31)
        local qty = type(line) == "table" and integer(line[2], 1, MAX_QTY)
        if not key or key == 0 or not qty then return nil end
        lines[i] = { recipeKey = key, qty = qty, part = line[3] == 1 or nil }
    end
    local bring, supplies = {}, {}
    for _, item in ipairs(type(payload.m) == "table" and payload.m or {}) do
        local id = type(item) == "table" and integer(item[1], 1, 2 ^ 31)
        local count = type(item) == "table" and integer(item[2], 1, 2 ^ 31)
        if not (id and count) then return nil end
        bring[id] = count
    end
    for _, itemID in ipairs(type(payload.p) == "table" and payload.p or {}) do
        local id = integer(itemID, 1, 2 ^ 31)
        if not id then return nil end
        supplies[id] = true
    end
    return lines, bring, supplies
end

-- Una richiesta: l'ordine ricevuto, e true se e' nuovo. nil se non si prende.
function OrderAsk:RecordAsk(sender, payload)
    local S = store()
    local db = S.db or S:Load()
    local key = "in:" .. sender .. ":" .. payload.id
    if db.orders[key] then return db.orders[key], false end
    if db.gone and db.gone[key] then return nil, false, "gone" end
    local lines, bring, supplies = readOrder(payload)
    if not lines then return nil, false, "invalid" end
    local open = 0
    for _, order in pairs(db.orders) do
        if order.side == States.IN and order.status == "asked" and order.requester == sender then open = open + 1 end
    end
    if open >= OrderAsk.MAX_OPEN_PER_SENDER then return nil, false, "too-many" end
    local order = {
        key = key, id = payload.id, side = States.IN, ask = true,
        requester = sender, crafter = self:Api().PlayerKey(),
        lines = lines, crafterSupplies = supplies, bring = bring,
        materials = {}, arrived = {}, promised = {}, batches = {}, deliveries = {}, crafted = {},
        mode = payload.d == "t" and "trade" or "mail",
        recipient = Codec.IsValidName(payload.r) and payload.r or nil,
        of = 0, status = "asked",
        createdAt = now(), updatedAt = now(), history = {},
    }
    db.orders[key] = order
    S:Note(order, "Asked by " .. sender)
    S:Changed("ask")
    return order, true
end

-- Le buste non ancora partite di un ordine non servono piu'.
local function dropUnsent(order)
    local db = store().db
    local kept = {}
    for _, job in ipairs(db.outbox) do
        if job.orderKey ~= order.key or job.sent then kept[#kept + 1] = job end
    end
    db.outbox = kept
end

local FROM_CRAFTER = {}

function FROM_CRAFTER.received(S, order)
    if order.status ~= "asked" then return nil end
    S:SetStatus(order, "accepted", "Accepted by " .. order.crafter)
    -- Niente da portare: la riga ha finito, resta l'ordine.
    if not next(order.materials or {}) then
        S:SetStatus(order, "sent", "Nothing to bring: the crafter has the materials")
        takeRows(order)
    end
    return "accepted"
end

function FROM_CRAFTER.declined(S, order)
    if order.status == "asked" or order.status == "accepted" then
        S:SetStatus(order, "declined", "Declined by " .. order.crafter)
    elseif order.status == "queued" or order.status == "sent" then
        dropUnsent(order)
        S:SetStatus(order, "returned", "Declined by " .. order.crafter)
    else
        return nil
    end
    return "declined"
end

-- Ha cominciato: i materiali li ha, anche se nessuno ha cliccato Given. Se pero'
-- gliene ho data una parte, in uno scambio, sta usando quella: il resto e' ancora
-- da dare, quindi le righe restano in lista e il prossimo scambio si riempie.
function FROM_CRAFTER.crafting(S, order)
    if order.status ~= "asked" and order.status ~= "accepted" then return nil end
    if next(order.given or {}) and next(OrderAsk:Owed(order)) then
        if order.status == "accepted" then return nil end
        S:SetStatus(order, "accepted", "The crafter started")
        return "crafting"
    end
    S:SetStatus(order, "sent", "The crafter started")
    takeRows(order)
    return "crafting"
end

function FROM_CRAFTER.shipped(S, order)
    if not States.IsOpen(order.side, order.status) then return nil end
    if order.status == "queued" then
        dropUnsent(order)
        S:SetStatus(order, "sent", "The mail was not needed")
    end
    takeRows(order)
    S:SetStatus(order, "delivered", "Done by " .. order.crafter)
    return "done"
end

-- Fatto e spedito: l'ordine lo chiude la busta quando arriva (OrderStore:RecordMail).
function FROM_CRAFTER.mailed(S, order)
    if not States.IsOpen(order.side, order.status) or order.onTheWay then return nil end
    if order.status == "queued" then dropUnsent(order) end
    takeRows(order)
    if order.status ~= "sent" then S:SetStatus(order, "sent", "The crafter has finished") end
    order.onTheWay = true
    S:Note(order, "The result is on its way by mail")
    return "mailed"
end

local FROM_REQUESTER = {}

-- Quello che ho in mano di un ordine sale fino a items, mai oltre quello che
-- l'ordine porta. Sono totali, non aggiunte: riceverli due volte non cambia
-- niente. true se e' salito qualcosa.
local function raiseArrived(order, items)
    local changed = false
    order.arrived = order.arrived or {}
    for itemID, count in pairs(items) do
        local n = math.min(count, (order.bring or {})[itemID] or 0)
        if n > (order.arrived[itemID] or 0) then
            order.arrived[itemID] = n
            changed = true
        end
    end
    return changed
end

-- Una parte dei materiali, in uno scambio; il resto nei prossimi.
function FROM_REQUESTER.gave(S, order, payload)
    if order.status == "asked" then S:SetStatus(order, "received", "The materials came before the answer") end
    if not S.WORKING[order.status] then return nil end
    local items = {}
    for _, item in ipairs(type(payload.g) == "table" and payload.g or {}) do
        local id = type(item) == "table" and integer(item[1], 1, 2 ^ 31)
        local count = type(item) == "table" and integer(item[2], 1, 2 ^ 31)
        if id and count then items[id] = count end
    end
    if not raiseArrived(order, items) then return nil end
    S:Note(order, "Part of the materials handed over")
    return "gave"
end

function FROM_REQUESTER.given(S, order)
    if order.status == "asked" then S:SetStatus(order, "received", "The materials came before the answer") end
    if not S.WORKING[order.status] then return nil end
    if not raiseArrived(order, order.bring or {}) then return nil end
    if order.status == "received" then
        S:SetStatus(order, "materials", "Materials handed over")
    else
        S:Note(order, "Materials handed over")
    end
    return "given"
end

function FROM_REQUESTER.withdrawn(S, order)
    if order.status ~= "asked" and order.status ~= "received" then return nil end
    S:SetStatus(order, "withdrawn", "Withdrawn by " .. order.requester)
    return "withdrawn"
end

function FROM_REQUESTER.closed(S, order)
    if not S.WORKING[order.status] then return nil end
    order.handedOver = true
    S:SetStatus(order, "shipped", "Marked as received by " .. order.requester)
    return "received"
end

-- Un messaggio di un compagno. Restituisce cosa e' cambiato, o nil.
function OrderAsk:Receive(sender, payload)
    if type(payload) ~= "table" or not Codec.IsValidId(payload.id) then return nil end
    if type(sender) ~= "string" or sender == "" or sender == self:Api().PlayerKey() then return nil end
    if not self:Api().InGuild(sender) then return nil end
    if payload.f ~= States.OUT and payload.f ~= States.IN then return nil end
    if type(payload.s) ~= "string" then return nil end
    local S = store()
    local db = S.db or S:Load()
    local fromRequester = payload.f == States.OUT
    local order = db.orders[fromRequester and ("in:" .. sender .. ":" .. payload.id) or ("out:" .. payload.id)]
    if order and not fromRequester and not S.SameName(order.crafter, sender) then return nil end
    if order and not order.ask then return nil end

    if payload.k == "ack" then
        if not order then return nil end
        order.heard = true
        if order.tell == payload.s then order.tell, order.tellAt = nil, nil end
        if self.tries then self.tries[order.key] = nil end
        S:Changed("ask-heard")
        return "heard", order
    end

    local what
    if fromRequester and (payload.k == "ask" or (payload.k == "tell"
            and (payload.s == "given" or payload.s == "gave"))) then
        local isNew, why
        order, isNew, why = self:RecordAsk(sender, payload)
        -- Troppe, o rovinata: chi l'ha mandata non riceve l'ack, e la vede come non letta.
        if not order and why ~= "gone" then
            trace("ask-refused from=%s id=%s reason=%s", sender, tostring(payload.id), tostring(why))
            return nil
        end
        if isNew and payload.k == "ask" then what = "new" end
    end
    if order and payload.k == "tell" then
        local handler = (fromRequester and FROM_REQUESTER or FROM_CRAFTER)[payload.s]
        what = handler and handler(S, order, payload) or nil
    end
    -- L'ack parte sempre, anche per un ordine che non c'e' piu': serve a
    -- smettere di ripetere.
    self:Api().Send(sender, { v = 1, k = "ack", f = fromRequester and States.IN or States.OUT, id = payload.id,
        s = payload.s })
    if what then
        S:Changed("ask-" .. what)
        self:Announce(what, order)
    end
    return what, order
end

function OrderAsk:OnCommReceived(prefix, text, distribution, sender)
    if prefix ~= PREFIX or distribution ~= "WHISPER" then return end
    local payload = self:Api().Decode(text)
    if type(payload) ~= "table" then return end
    self:Receive(self:Api().MemberKey(sender), payload)
end

function OrderAsk:OnEnable()
    if self.RegisterComm then self:RegisterComm(PREFIX) end
    if self.ScheduleRepeatingTimer then self:ScheduleRepeatingTimer("Pump", OrderAsk.RETRY_SECONDS) end
end
