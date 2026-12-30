local Addon = _G.RecipeRegistry
local TradeFill = Addon:NewModule("TradeFill", "AceEvent-3.0", "AceTimer-3.0")
Addon.TradeFill = TradeFill

-- Lo scambio con un compagno con cui c'e' un ordine: quello che gli devo ci
-- entra da solo. A chi crafta per me i materiali, se ha accettato una richiesta
-- fatta con Ask; a chi ha ordinato da me i pezzi finiti.
--
-- Uno scambio porta sei pile, e un ordine di tanti enchant ne chiede di piu':
-- quello che non ci sta va nello scambio dopo, che riparte da dove si era
-- rimasti (OrderAsk:AddGiven). L'incantatore consuma solo quello che ha nelle sue
-- borse, quindi l'incantamento e' un altro scambio (l'utente, 28/12). In quello,
-- a chi ha chiesto l'incantamento, nel settimo posto entra il pezzo che indossa
-- (Pieces): da li' non cambia proprietario, quindi non si rischia niente.
--
-- L'incantamento lo lancia l'artigiano; qui si conta. Conta quando lo scambio
-- va, non quando finisce il lancio: se lo scambio salta non e' fatto (HoldCast).
-- Dato tutto, pezzi e incantamenti, l'ordine si chiude da solo: e' il Mark as
-- traded di prima.
--
-- Qui la vecchia regola "l'addon non tocca e non legge la finestra di scambio"
-- cambia apposta. I paletti:
--   * solo con l'artigiano di un ordine mio, accettato (OrderAsk:CanProceed), o
--     con chi ha fatto l'ordine che sto craftando;
--   * da solo riempie quando in borsa c'e' tutto quello che l'ordine aspetta
--     ancora, e per i pezzi quando sono stati craftati per lui; altrimenti lo
--     dice, e mette quello che c'e' con un clic;
--   * usa solo i posti liberi, e non toglie niente;
--   * non accetta mai: quello lo fa il giocatore, dopo aver guardato;
--   * accettato lo scambio non tocca piu' niente.
--
-- Provato in gioco il 28/12: ClickTradeButton da un timer funziona. Il 30/12: il
-- settimo posto prende anche un pezzo indossato, e aprire Enchanting con lo
-- scambio aperto non lo chiude.
--
-- Riempie un passo alla volta, e ogni passo riparte da quello che c'e' davvero
-- nelle borse e nella finestra: una pila tolta a mano, o divisa a meta', non lo
-- confonde. Ogni chiamata al gioco passa da self.api, che la spec sostituisce.
local Plan = Addon.OrdersMailPlan
local States = Addon.OrderStates

-- Dove si porta il pezzo di ogni tipo (Data/Metadata/EnchantSlots.lua), e cosa ci
-- va: il posto del personaggio e' lo stesso per uno scudo e una seconda arma.
local ONE_HAND = { INVTYPE_WEAPON = true, INVTYPE_WEAPONMAINHAND = true, INVTYPE_WEAPONOFFHAND = true,
    INVTYPE_2HWEAPON = true }
local WORN = {
    NECK = { slots = { 2 }, fits = { INVTYPE_NECK = true } },
    CHEST = { slots = { 5 }, fits = { INVTYPE_CHEST = true, INVTYPE_ROBE = true } },
    FEET = { slots = { 8 }, fits = { INVTYPE_FEET = true } },
    WRIST = { slots = { 9 }, fits = { INVTYPE_WRIST = true } },
    HANDS = { slots = { 10 }, fits = { INVTYPE_HAND = true } },
    BACK = { slots = { 15 }, fits = { INVTYPE_CLOAK = true } },
    WEAPON = { slots = { 16, 17 }, fits = ONE_HAND },
    TWOHAND = { slots = { 16 }, fits = { INVTYPE_2HWEAPON = true } },
    SHIELD = { slots = { 17 }, fits = { INVTYPE_SHIELD = true } },
    OFFHAND = { slots = { 17 }, fits = { INVTYPE_HOLDABLE = true } },
}

local CHANGED_MESSAGE = "RR_TRADE_FILL_CHANGED"
TradeFill.CHANGED_MESSAGE = CHANGED_MESSAGE

local TRADE_SLOTS = 6           -- MAX_TRADABLE_ITEMS di Blizzard
local ENCHANT_SLOT = 7
local START_DELAY = 0.3         -- l'oggetto trascinato sul giocatore entra per primo
local POLL = 0.1
local PUT_TIMEOUT = 2
local SPLIT_TIMEOUT = 3
local CURSOR_TIMEOUT = 5
local CONFIRM_TIMEOUT = 5       -- dopo la chiusura, per sapere se e' andato
local MAX_STEPS = 40            -- sei pile e le loro divisioni ci stanno larghe

local REASONS = {
    ["cursor-busy"] = "Something is on the cursor.",
    ["no-free-slot"] = "A stack has to be split and your bags are full.",
    ["split-failed"] = "A stack could not be split.",
    ["put-failed"] = "The game did not take an item: drag it in by hand, it counts all the same.",
    ["locked"] = "Some materials are locked in your bags: wait a moment and try again.",
}
TradeFill.REASONS = REASONS

local function ask() return Addon.OrderAsk end
local function store() return Addon.OrderStore end

local function trace(fmt, ...)
    if Addon.Tracef then pcall(Addon.Tracef, Addon, "orders", fmt, ...) end
end

local function copy(items)
    local out = {}
    for itemID, count in pairs(items or {}) do out[itemID] = count end
    return out
end

-- ---------------------------------------------------------------- il gioco

local function defaultApi()
    local api = {}
    -- Le borse le legge e le muove chi spedisce: stesse pile utilizzabili, stessi
    -- spazi liberi per una pila divisa.
    local function mail() return Addon.MailSend.api end
    function api.ReadBags() return mail().ReadBags() end
    function api.SlotInfo(bag, slot) return mail().SlotInfo(bag, slot) end
    function api.Split(bag, slot, count) mail().Split(bag, slot, count) end
    function api.Pickup(bag, slot) mail().Pickup(bag, slot) end
    function api.CursorHasItem() return mail().CursorHasItem() end
    function api.ClearCursor() mail().ClearCursor() end
    function api.BagCount(itemID) return Addon.ShoppingList.BagCount(itemID) end

    -- Con chi si scambia, come chiave del registro ("Nome Cognome").
    function api.Partner()
        local name, surname
        if _G.UnitNameUnmodified then name, surname = _G.UnitNameUnmodified("NPC") end
        if _G.issecretvalue and _G.issecretvalue(name) then return nil end
        if type(name) ~= "string" or name == "" then return nil end
        if type(surname) == "string" and surname ~= "" then return name .. " " .. surname end
        return name
    end

    -- L'oggetto in un posto mio: id e quantita', o nil se e' vuoto.
    function api.TradeItem(slot)
        if not _G.GetTradePlayerItemInfo then return nil end
        local _, _, count, _, _, _, _, itemID = _G.GetTradePlayerItemInfo(slot)
        itemID = tonumber(itemID)
        if not itemID or itemID <= 0 then return nil end
        return itemID, tonumber(count) or 1
    end
    function api.Put(slot) _G.ClickTradeButton(slot) end

    -- Quello che indosso in un posto: id e tipo ("INVTYPE_WRIST"), o nil.
    function api.Worn(slot)
        local itemID = _G.GetInventoryItemID and _G.GetInventoryItemID("player", slot)
        if not itemID then return nil end
        return itemID, (select(4, Addon.Compat.GetItemInfoInstant(itemID)))
    end
    function api.PickupWorn(slot) _G.PickupInventoryItem(slot) end

    -- L'incantamento in sospeso sui due oggetti del settimo posto. E' il nome della
    -- spell per intero: "Enchant Boots - Minor Stamina" (registro del 30/12).
    function api.Enchantments()
        local mine, theirs
        if _G.GetTradePlayerItemInfo then mine = select(5, _G.GetTradePlayerItemInfo(ENCHANT_SLOT)) end
        if _G.GetTradeTargetItemInfo then theirs = select(6, _G.GetTradeTargetItemInfo(ENCHANT_SLOT)) end
        return mine, theirs
    end

    -- Il clic su Trade, prima che il gioco chiuda la finestra.
    function api.HookAccept(callback)
        if not (_G.hooksecurefunc and _G.AcceptTrade) then return end
        _G.hooksecurefunc("AcceptTrade", callback)
    end
    function api.IsCompleteMessage(message)
        return _G.ERR_TRADE_COMPLETE ~= nil and message == _G.ERR_TRADE_COMPLETE
    end
    function api.IsCancelMessage(message)
        return _G.ERR_TRADE_CANCELLED ~= nil and message == _G.ERR_TRADE_CANCELLED
    end
    return api
end

function TradeFill:Api()
    if not self.api then self.api = defaultApi() end
    return self.api
end

function TradeFill:SetApi(api) self.api = api end

local function enabled()
    local profile = Addon.db and Addon.db.profile
    return not (profile and profile.orders and profile.orders.fillTrades == false)
end

-- ---------------------------------------------------------------- cosa ci va

local function byAge(a, b)
    if (a.createdAt or 0) ~= (b.createdAt or 0) then return (a.createdAt or 0) < (b.createdAt or 0) end
    return a.key < b.key
end

-- Gli ordini miei che aspettano i materiali da dare a questa persona, il piu'
-- vecchio per primo. unanswered: anche quelli a cui non ha ancora risposto.
function TradeFill:OrdersFor(partner, unanswered)
    local out = {}
    if not partner then return out end
    local S, me = store(), ask():Api().PlayerKey()
    for _, order in ipairs(S:List(States.OUT, true)) do
        if order.ask and order.requester == me and S.SameName(order.crafter, partner)
            and (ask():CanProceed(order) or (unanswered and order.status == "asked"))
            and next(ask():Owed(order)) then
            out[#out + 1] = order
        end
    end
    table.sort(out, byAge)
    return out
end

-- Gli ordini che sto craftando per questa persona, o il cui risultato va a lei
-- (un alt di chi ha ordinato), nello stesso ordine.
function TradeFill:ResultsFor(partner)
    local out = {}
    if not (partner and Addon.Crafting) then return out end
    local S, me = store(), ask():Api().PlayerKey()
    for _, order in ipairs(S:List(States.IN, true)) do
        if S.WORKING[order.status] and not order.warning and not order.delivering
            and (order.crafter == nil or order.crafter == me)
            and (S.SameName(order.requester, partner) or S.SameName(order.recipient, partner)) then
            out[#out + 1] = order
        end
    end
    table.sort(out, byAge)
    return out
end

-- Quello che devo a questa persona, un ordine alla volta: { order, owed (id ->
-- quantita'), auto (si puo' mettere senza chiedere), missing (quello che in
-- borsa non c'e'), result (true: pezzi finiti, non materiali) }.
--
-- I pezzi si offrono anche se non li ha contati il Craft (fatti prima, o
-- altrove), ma allora con il bottone: chi ha in borsa le sue pozioni non se le
-- vede entrare nello scambio in cui arrivano i materiali.
function TradeFill:Dues(partner)
    local out, taken = {}, {}
    for _, order in ipairs(self:OrdersFor(partner)) do
        local ready, short = ask():RowsReady(order)
        out[#out + 1] = { order = order, owed = ask():Owed(order), auto = ready, missing = short or {} }
    end
    for _, order in ipairs(self:ResultsFor(partner)) do
        local items, _, crafted = Addon.Crafting:TradePieces(order)
        local owed, whole = {}, true
        for itemID, count in pairs(items) do
            local have = math.min(count, self:Api().BagCount(itemID) - (taken[itemID] or 0))
            if have < count then whole = false end
            if have > 0 then
                owed[itemID] = have
                taken[itemID] = (taken[itemID] or 0) + have
            end
        end
        if next(owed) then
            out[#out + 1] = { order = order, owed = owed, auto = crafted and whole, missing = {}, result = true }
        end
    end
    return out
end

-- Gli incantamenti che questa persona aspetta: { label, left, order, recipeKey,
-- spellID }, uno per ricetta e per ordine.
function TradeFill:EnchantsFor(partner)
    local out = {}
    for _, order in ipairs(self:ResultsFor(partner)) do
        local _, enchants = Addon.Crafting:TradePieces(order)
        for _, enchant in ipairs(enchants) do
            enchant.order = order
            out[#out + 1] = enchant
        end
    end
    return out
end

-- Gli incantamenti che aspetto io da questa persona, a materiali dati:
-- { order, recipeKey, label, slot, itemID }. slot e itemID sono il pezzo che
-- indosso e che ci va, se c'e' e se non l'ho gia' fatto incantare adesso: due
-- incantamenti uguali sono per due pezzi diversi, e il secondo non lo si indovina.
function TradeFill:Pieces(partner)
    local out = {}
    if not (partner and Addon.Data and Addon.Data.GetRecipeDisplayInfo) then return out end
    local S, me, api = store(), ask():Api().PlayerKey(), self:Api()
    local orders = {}
    for _, order in ipairs(S:List(States.OUT, true)) do
        if order.ask and order.requester == me and S.SameName(order.crafter, partner) and not order.onTheWay
            and (order.status == "accepted" or order.status == "sent") and not next(ask():Owed(order)) then
            orders[#orders + 1] = order
        end
    end
    table.sort(orders, byAge)
    for _, order in ipairs(orders) do
        for _, line in ipairs(order.lines) do
            local info = not line.part and Addon.Data:GetRecipeDisplayInfo(line.recipeKey)
            if info and info.directEnchant and line.qty > ((order.enchanted or {})[line.recipeKey] or 0) then
                local piece = { order = order, recipeKey = line.recipeKey, label = info.label }
                local worn = WORN[(Addon.EnchantSlots or {})[tonumber(info.spellID)] or false]
                for _, slot in ipairs(worn and worn.slots or {}) do
                    local itemID, kind = api.Worn(slot)
                    if itemID and worn.fits[kind] and (self.done or {})[slot] ~= itemID and not piece.slot then
                        piece.slot, piece.itemID = slot, itemID
                    end
                end
                out[#out + 1] = piece
            end
        end
    end
    return out
end

-- Quello da fare in questo scambio: il primo che ha un pezzo pronto, o il primo.
function TradeFill:NextPiece(partner)
    local pieces = self:Pieces(partner)
    for _, piece in ipairs(pieces) do
        if piece.slot then return piece end
    end
    return pieces[1]
end

-- Scambio andato con un incantamento sul mio pezzo: quell'ordine ne ha uno in
-- meno, e il pezzo non si ripropone.
function TradeFill:CountPiece(trade)
    if not (trade.myEnchant and trade.myPiece) then return end
    local found
    for _, piece in ipairs(self:Pieces(trade.partner)) do
        if piece.label == trade.myEnchant then found = found or piece end
    end
    if not found and trade.piece and trade.piece.itemID == trade.myPiece then found = trade.piece end
    if found then
        found.order.enchanted = found.order.enchanted or {}
        found.order.enchanted[found.recipeKey] = (found.order.enchanted[found.recipeKey] or 0) + 1
    end
    self.done = self.done or {}
    for _, slot in ipairs(trade.piece and { trade.piece.slot } or { 2, 5, 8, 9, 10, 15, 16, 17 }) do
        if self:Api().Worn(slot) == trade.myPiece then
            self.done[slot] = trade.myPiece
            break
        end
    end
    trace("trade-piece item=%s enchant=%s order=%s", tostring(trade.myPiece), tostring(trade.myEnchant),
        tostring(found and found.order.id))
end

function TradeFill:HasBusiness(partner)
    return #self:OrdersFor(partner) > 0 or #self:EnchantsFor(partner) > 0 or #self:Dues(partner) > 0
        or #self:Pieces(partner) > 0
end

-- Quello che ho messo nei sei posti, id -> quantita', e il primo posto libero.
function TradeFill:Offered()
    local api = self:Api()
    local items, free = {}, nil
    for slot = 1, TRADE_SLOTS do
        local itemID, count = api.TradeItem(slot)
        if itemID then
            items[itemID] = (items[itemID] or 0) + count
        else
            free = free or slot
        end
    end
    return items, free
end

-- Cosa manca nella finestra: want, id -> quantita' da aggiungere, sommato sugli
-- ordini, e missing, quello che in borsa non c'e' (di quegli ordini, da solo,
-- non si mette niente). all: il giocatore vuole mettere quello che c'e'.
function TradeFill:Want(partner, all)
    local want, missing = {}, {}
    local inside = self:Offered()
    for _, due in ipairs(self:Dues(partner)) do
        for itemID, count in pairs(due.missing) do missing[itemID] = (missing[itemID] or 0) + count end
        for itemID, count in pairs(due.owed) do
            local there = math.min(count, inside[itemID] or 0)
            if there > 0 then inside[itemID] = inside[itemID] - there end
            if (due.auto or all) and count > there then want[itemID] = (want[itemID] or 0) + count - there end
        end
    end
    return want, missing
end

-- ---------------------------------------------------------------- riempire

function TradeFill:Changed()
    if self.SendMessage then self:SendMessage(CHANGED_MESSAGE) end
end

-- Quello che la striscia sotto la finestra mostra (UI/TradeBar.lua): { kind =
-- "filling" | "done" | "missing" | "failed" | "off", reason, left (quello che non
-- e' ancora nella finestra), missing (quello che non e' in borsa), full, gives
-- (ci sono materiali da dare), results (pezzi finiti), enchants (EnchantsFor),
-- piece (il mio pezzo da incantare: label, itemID se e' uno che indosso, inside
-- se nel posto in basso c'e' gia' qualcosa, mine se ce l'ha messo l'addon) }.
-- nil: con questa persona non c'e' niente da fare.
function TradeFill:GetState()
    local trade = self.trade
    return trade and trade.open and trade.state or nil
end

function TradeFill:SetState(trade, kind, reason)
    local want, missing = self:Want(trade.partner, true)
    local _, slot = self:Offered()
    trade.running = kind == "filling" and trade.running or nil
    trade.state = { kind = kind, reason = reason, left = want, missing = missing, partner = trade.partner,
        full = slot == nil, enchants = self:EnchantsFor(trade.partner) }
    for _, due in ipairs(self:Dues(trade.partner)) do trade.state[due.result and "results" or "gives"] = true end
    local inside = self:Api().TradeItem(ENCHANT_SLOT)
    local mine = inside and trade.piece and trade.piece.itemID == inside
    local piece = mine and trade.piece or self:NextPiece(trade.partner)
    if piece then
        trade.state.piece = { label = piece.label, itemID = piece.itemID, inside = inside, mine = mine or false }
    end
    trace("trade-fill %s reason=%s", kind, tostring(reason))
    self:Changed()
end

-- Aspetta che test() sia vero, al piu' timeout secondi, poi chiama whenDone(esito).
-- Se intanto lo scambio finisce, o si accetta, non chiama piu' nessuno.
function TradeFill:WaitFor(trade, run, test, timeout, whenDone)
    local waited = 0
    local function look()
        if not self:IsRunning(trade, run) then return end
        if test() then return whenDone(true) end
        if waited >= timeout then return whenDone(false) end
        waited = waited + POLL
        self:ScheduleTimer(look, POLL)
    end
    look()
end

function TradeFill:IsRunning(trade, run)
    return trade == self.trade and trade.open and trade.running == run
end

-- all: metti quello che c'e', anche se non basta (il bottone della striscia).
function TradeFill:Fill(all)
    local trade = self.trade
    if not (trade and trade.open) or trade.accepted then return false end
    self.runs = (self.runs or 0) + 1
    trade.running, trade.steps, trade.pieceTried = self.runs, 0, nil
    trade.all = all == true
    self:SetState(trade, "filling")
    self:Step(trade, trade.running)
    return true
end

local function pickNext(attachments)
    for _, attachment in ipairs(attachments) do
        if not attachment.split then return attachment end
    end
    return attachments[1]
end

function TradeFill:Step(trade, run)
    if not self:IsRunning(trade, run) then return end
    local api = self:Api()
    trade.steps = trade.steps + 1
    if trade.steps > MAX_STEPS then return self:SetState(trade, "failed", "put-failed") end
    if api.CursorHasItem() then
        return self:WaitFor(trade, run, function() return not api.CursorHasItem() end, CURSOR_TIMEOUT, function(ok)
            if ok then return self:Step(trade, run) end
            self:SetState(trade, "failed", "cursor-busy")
        end)
    end

    if not trade.pieceTried then
        trade.pieceTried = true
        local piece = not api.TradeItem(ENCHANT_SLOT) and self:NextPiece(trade.partner)
        if piece and piece.slot then
            trade.piece = piece
            api.PickupWorn(piece.slot)
            if api.CursorHasItem() then api.Put(ENCHANT_SLOT) end
            -- Non entrato: la striscia dice di metterlo a mano, il resto va avanti.
            return self:WaitFor(trade, run, function() return api.TradeItem(ENCHANT_SLOT) ~= nil end, PUT_TIMEOUT, function()
                if api.CursorHasItem() then api.ClearCursor() end
                self:Step(trade, run)
            end)
        end
    end

    local want, missing = self:Want(trade.partner, trade.all)
    local _, slot = self:Offered()
    if not next(want) or not slot then
        return self:SetState(trade, next(missing) and slot and "missing" or "done")
    end
    local slots, free, locked = api.ReadBags()
    local attachments = Plan.Attachments(slots, want)
    local attachment = pickNext(attachments)
    if not attachment then
        for itemID in pairs(want) do
            -- Una pila gia' nella finestra e' bloccata anche lei, e non conta:
            -- want l'ha gia' tolta. Se resta altro di bloccato, si dice.
            local inside = self:Offered()[itemID] or 0
            if ((locked or {})[itemID] or 0) > inside then return self:SetState(trade, "failed", "locked") end
        end
        return self:SetState(trade, "missing")
    end

    if attachment.split then
        -- Il gioco prende solo una pila vera: la parte che serve va prima in uno
        -- spazio libero, e al passo dopo e' una pila della misura giusta.
        local target = free[1]
        if not target then return self:SetState(trade, "failed", "no-free-slot") end
        api.Split(attachment.bag, attachment.slot, attachment.count)
        api.Pickup(target.bag, target.slot)
        return self:WaitFor(trade, run, function()
            local info = api.SlotInfo(target.bag, target.slot)
            return info ~= nil and info.itemID == attachment.itemID and info.count == attachment.count and not info.locked
        end, SPLIT_TIMEOUT, function(ok)
            if ok then return self:Step(trade, run) end
            if api.CursorHasItem() then api.ClearCursor() end
            self:SetState(trade, "failed", "split-failed")
        end)
    end

    api.Pickup(attachment.bag, attachment.slot)
    api.Put(slot)
    self:WaitFor(trade, run, function() return api.TradeItem(slot) ~= nil end, PUT_TIMEOUT, function(ok)
        if ok then return self:Step(trade, run) end
        if api.CursorHasItem() then api.ClearCursor() end
        self:SetState(trade, "failed", "put-failed")
    end)
end

-- ---------------------------------------------------------------- com'e' finito

-- Quello che c'e' nella finestra quando la accetto: se lo scambio va, e' quello
-- che ho dato. counts: quanti ne avevo in borsa, per la prova del nove.
--
-- enchanted: sull'oggetto dell'altro c'e' un incantamento in sospeso. Se lo
-- toglie o lo cambia, lo scambio va accettato di nuovo, e si rilegge.
function TradeFill:Snapshot(trade)
    local items = self:Offered()
    local mine, theirs = self:Api().Enchantments()
    trade.enchanted, trade.myEnchant, trade.myPiece = theirs ~= nil, mine, (self:Api().TradeItem(ENCHANT_SLOT))
    trade.agreed, trade.counts = items, {}
    for itemID in pairs(items) do trade.counts[itemID] = self:Api().BagCount(itemID) end
end

-- Lo scambio e' andato: quello che ho dato va agli ordini, il piu' vecchio per
-- primo. Uno senza risposta conta solo se gli ho dato tutto: con i materiali in
-- mano, la risposta l'ha data.
function TradeFill:Commit(trade)
    if trade.committed then return end
    trade.committed = true
    self:CountPiece(trade)
    local left = copy(trade.agreed)
    for _, order in ipairs(self:OrdersFor(trade.partner, true)) do
        local owed, take, whole = ask():Owed(order), {}, true
        for itemID, count in pairs(owed) do
            local n = math.min(count, left[itemID] or 0)
            if n > 0 then take[itemID] = n end
            if n < count then whole = false end
        end
        if whole or ask():CanProceed(order) then
            local result = ask():AddGiven(order, take)
            if result then
                for itemID, n in pairs(take) do left[itemID] = left[itemID] - n end
                trace("trade-given order=%s result=%s", tostring(order.id), result)
                self:Report(order, result)
            end
        end
    end
    -- E i pezzi finiti a chi li aspettava. touched: gli ordini da chiudere, se
    -- non resta altro.
    local touched = {}
    for _, order in ipairs(self:ResultsFor(trade.partner)) do
        local take = {}
        for itemID, count in pairs((Addon.Crafting:TradePieces(order))) do
            local n = math.min(count, left[itemID] or 0)
            if n > 0 then
                take[itemID] = n
                left[itemID] = left[itemID] - n
            end
        end
        if next(take) then
            store():AddHanded(order, take)
            touched[order] = true
        end
    end
    self:CountCast(trade, touched)
    for order in pairs(touched) do self:Finish(order) end
end

-- ---------------------------------------------------------------- l'incantamento

local function enchantOf(self, partner, spellID)
    if not spellID then return nil end
    for _, enchant in ipairs(self:EnchantsFor(partner)) do
        if enchant.spellID == spellID then return enchant end
    end
    return nil
end

-- Un lancio riuscito (Crafting:OnSpellSucceeded): e' uno di quelli che aspetta
-- la persona con cui sto scambiando? Allora true, e lo conta lo scambio. Il
-- segnale puo' arrivare a lancio finito, con lo scambio ancora aperto, o quando
-- lo scambio e' andato: valgono tutti e due. Lanciarne un altro sullo stesso
-- oggetto prende il posto del primo.
function TradeFill:HoldCast(spellID)
    local trade = self.trade
    if not trade or trade.over or trade.cancelled then return false end
    if not enchantOf(self, trade.partner, spellID) then return false end
    trade.cast = spellID
    trace("trade-cast held spell=%s open=%s", tostring(spellID), tostring(trade.open))
    if trade.committed then
        local touched = {}
        self:CountCast(trade, touched)
        for order in pairs(touched) do self:Finish(order) end
    end
    return true
end

-- Lo scambio e' andato, e con lui l'incantamento. Senza quello in sospeso letto
-- quando si e' accettato non e' certo che fosse per lui: si conta come un craft
-- qualunque, e l'ordine non si chiude da solo.
function TradeFill:CountCast(trade, touched)
    local spellID = trade.cast
    trade.cast = nil
    local enchant = enchantOf(self, trade.partner, spellID)
    if not enchant then return end
    if not trade.enchanted then return Addon.Crafting:OnCrafted(spellID) end
    Addon.Crafting:CountTraded(spellID, enchant.order.key, enchant.recipeKey)
    touched[enchant.order] = true
end

-- Dato qualcosa di questo ordine: se era tutto si chiude, e chi l'ha fatto lo sa.
function TradeFill:Finish(order)
    local items, enchants = Addon.Crafting:TradePieces(order)
    local who = Addon.Style and Addon.Style.MemberName(order.requester) or order.requester
    if not next(items) and #enchants == 0 then
        if store():HandOver(order.key) and Addon.Print then
            Addon:Print(string.format("Everything for %s is done: the order is closed.", who))
        end
        return
    end
    if order.handed then store():Note(order, "Part of the result handed over") end
    if Addon.Print then
        local left = TradeFill.ItemsText(items)
        local todo = TradeFill.EnchantsText(enchants)
        Addon:Print(string.format("Still to do for %s: %s.", who,
            left ~= "" and todo ~= "" and (left .. ", " .. todo) or (left .. todo)))
    end
end

function TradeFill:Report(order, result)
    if not Addon.Print then return end
    local who = Addon.Style and Addon.Style.MemberName(order.crafter) or order.crafter
    if result == "all" then
        Addon:Print(string.format("%s has all the materials. The order stays in your list until it's done.", who))
    else
        Addon:Print(string.format("%s still needs %s. Trade again and the rest goes in by itself.", who,
            TradeFill.ItemsText(ask():Owed(order))))
    end
end

-- "40 Large Brilliant Shard, 2 Righteous Orb"
function TradeFill.ItemsText(items)
    local parts = {}
    for itemID, count in pairs(items or {}) do
        parts[#parts + 1] = string.format("%d %s", count, Addon.ShoppingList.ItemName(itemID) or ("item " .. itemID))
    end
    table.sort(parts)
    return table.concat(parts, ", ")
end

-- "2x Enchant Weapon - Crusader, Enchant Weapon - Agility"
function TradeFill.EnchantsText(enchants)
    local parts = {}
    for _, enchant in ipairs(enchants or {}) do
        parts[#parts + 1] = (enchant.left > 1 and (enchant.left .. "x ") or "") .. enchant.label
    end
    return table.concat(parts, ", ")
end

-- Finito o annullato? TRADE_CLOSED arriva in tutti e due i casi. Lo dice il
-- messaggio del gioco, o le borse: quello che era nella finestra non c'e' piu'.
function TradeFill:Settle(trade)
    if trade.committed or trade.cancelled or not (trade.agreed and next(trade.agreed)) then return end
    local waited = 0
    local function gone()
        for itemID, count in pairs(trade.agreed) do
            if self:Api().BagCount(itemID) > trade.counts[itemID] - count then return false end
        end
        return true
    end
    local function look()
        if trade.committed or trade.cancelled then return end
        if gone() then
            trace("trade-settled by=bags")
            return self:Commit(trade)
        end
        if waited >= CONFIRM_TIMEOUT then return end
        waited = waited + 0.25
        self:ScheduleTimer(look, 0.25)
    end
    look()
end

-- ---------------------------------------------------------------- eventi

function TradeFill:OnTradeShow()
    if self.trade and self.trade.open then return end
    local trade = { open = true, partner = self:Api().Partner() }
    self.trade = trade
    trace("trade-show partner=%s orders=%d results=%d", tostring(trade.partner), #self:OrdersFor(trade.partner),
        #self:ResultsFor(trade.partner))
    self:Begin(trade)
end

function TradeFill:Begin(trade)
    if trade.begun or not self:HasBusiness(trade.partner) then return end
    trade.begun = true
    if not enabled() then return self:SetState(trade, "off") end
    self:ScheduleTimer(function()
        if self.trade == trade and trade.open and not trade.running then self:Fill(false) end
    end, START_DELAY)
end

-- L'artigiano clicca Accept con lo scambio gia' aperto: si comincia adesso. Se
-- si era gia' cominciato, la striscia si rifa' con quello che e' cambiato.
function TradeFill:OnOrdersChanged()
    local trade = self.trade
    if not (trade and trade.open) then return end
    if not trade.begun then return self:Begin(trade) end
    if not trade.state or trade.running or trade.accepted then return end
    if self:HasBusiness(trade.partner) then return self:OnItemChanged() end
    trade.state = nil
    self:Changed()
end

function TradeFill:OnAcceptUpdate(_, mine, theirs)
    local trade = self.trade
    if not (trade and trade.open) then return end
    local enchantMine, enchantTheirs = self:Api().Enchantments()
    trace("trade-accept mine=%s theirs=%s enchant=%s/%s", tostring(mine), tostring(theirs), tostring(enchantMine),
        tostring(enchantTheirs))
    trade.accepted = mine == 1 or mine == true
    if trade.accepted and not trade.clicked then self:Snapshot(trade) end
end

-- Il clic su Trade: con l'altro gia' d'accordo lo scambio puo' chiudersi prima
-- di TRADE_ACCEPT_UPDATE, e con i posti gia' vuoti: visto il clic, vale quello.
function TradeFill:OnAcceptClick()
    local trade = self.trade
    if not (trade and trade.open) then return end
    trade.clicked = true
    self:Snapshot(trade)
end

-- Una pila aggiunta o tolta a mano: la striscia dice cosa manca adesso.
function TradeFill:OnItemChanged()
    local trade = self.trade
    if not (trade and trade.open and trade.state) or trade.running then return end
    if next((self:Want(trade.partner, true))) then
        self:SetState(trade, trade.state.kind, trade.state.reason)
    else
        self:SetState(trade, "done")
    end
end

function TradeFill:OnTradeClosed()
    local trade = self.trade
    if not (trade and trade.open) then return end
    trade.open, trade.running = false, nil
    trace("trade-closed agreed=%s cast=%s", tostring(trade.agreed ~= nil), tostring(trade.cast))
    self:Changed()
    self:Settle(trade)
    -- Dopo un po' non e' piu' lo scambio di nessun lancio. Uno rimasto in
    -- sospeso, senza che il gioco abbia detto com'e' finita, si conta come prima.
    self:ScheduleTimer(function()
        trade.over = true
        local spellID = trade.cast
        trade.cast = nil
        if spellID and not trade.cancelled then Addon.Crafting:OnCrafted(spellID) end
    end, CONFIRM_TIMEOUT + 0.5)
end

function TradeFill:OnInfoMessage(_, _, message)
    local trade = self.trade
    if not trade or trade.committed or trade.cancelled then return end
    if _G.issecretvalue and _G.issecretvalue(message) then return end
    if self:Api().IsCompleteMessage(message) then
        trace("trade-settled by=message")
        self:Commit(trade)
    elseif self:Api().IsCancelMessage(message) then
        trade.cancelled = true
    end
end

-- Un incantamento lanciato con uno scambio aperto: il registro dice quando il
-- gioco lo conta, prima o dopo che i due accettano. HoldCast regge tutti e due.
function TradeFill:OnSpellSucceeded(_, unit, _, spellID)
    local trade = self.trade
    if unit ~= "player" or not (trade and trade.open) then return end
    local mine, theirs = self:Api().Enchantments()
    trace("trade-cast spell=%s enchant=%s/%s", tostring(spellID), tostring(mine), tostring(theirs))
end

function TradeFill:OnEnable()
    for event, handler in pairs({ TRADE_SHOW = "OnTradeShow", TRADE_CLOSED = "OnTradeClosed",
        TRADE_ACCEPT_UPDATE = "OnAcceptUpdate", TRADE_PLAYER_ITEM_CHANGED = "OnItemChanged",
        UI_INFO_MESSAGE = "OnInfoMessage", UNIT_SPELLCAST_SUCCEEDED = "OnSpellSucceeded" }) do
        pcall(self.RegisterEvent, self, event, handler)
    end
    self:RegisterMessage(store().CHANGED_MESSAGE, "OnOrdersChanged")
    self:Api().HookAccept(function() self:OnAcceptClick() end)
end
