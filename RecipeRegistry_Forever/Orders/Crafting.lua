local Addon = _G.RecipeRegistry

-- Il bottone "Craft next": dalla lista della spesa o dagli ordini ricevuti, il
-- prossimo craft che si puo' fare adesso, lanciato senza cercare la ricetta
-- nella finestra di Blizzard. Un clic, una ricetta: C_TradeSkillUI.CraftRecipe
-- con quante volte servono e i materiali bastano, come fa TSM.
--
-- Il mestiere deve essere aperto. Su Forever nemmeno TSM lo apre da codice: si
-- apre con un bottone protetto che lancia lo spell del mestiere, e quello sta
-- in UI/CraftButton.lua. Qui si dice solo quale mestiere aprire.
--
-- Aprire e craftare non stanno in un clic solo. CraftRecipe vuole un clic o un
-- tasto vero: provato in gioco il 23/12, da /run parte, dallo stesso /run
-- dentro un C_Timer.After di 2 secondi no. Quindi non si puo' lanciare il craft
-- da solo quando il mestiere aperto dal primo clic e' pronto: il secondo clic
-- serve, come in TSM, e cade sullo stesso bottone diventato "Craft N".
-- E la finestra di Blizzard resta aperta finche' i craft non finiscono:
-- chiuderla ferma la serie dopo il primo pezzo (provato lo stesso giorno).
--
-- Dal 26/12 la richiude l'addon, ma solo quando l'ha aperta lui (il clic sul
-- gemello) e la serie lanciata dal bottone e' finita da sola, non interrotta,
-- e in quel mestiere non c'e' altro di pronto. Una finestra aperta a mano la
-- chiude chi l'ha aperta. Si aspetta un secondo dopo l'ultimo pezzo: il tempo
-- che le borse si aggiornino, perche' il pezzo appena fatto puo' essere il
-- materiale della riga dopo.
--
-- Conta anche i craft fatti, da UNIT_SPELLCAST_SUCCEEDED: l'evento del pezzo
-- fatto (TRADE_SKILL_ITEM_CRAFTED_RESULT) non dice la ricetta. Un craft lanciato
-- da qui va a chi lo ha chiesto, la voce della lista o l'ordine; uno lanciato
-- dalla finestra di Blizzard va all'ordine ricevuto piu' vecchio che ne ha
-- bisogno, e la lista non la tocca: chi tiene la lista per farsi fare le cose
-- da un altro non deve vedersela svuotare dai propri craft.
local Crafting = Addon:NewModule("Crafting", "AceEvent-3.0")
Addon.Crafting = Crafting

local CHANGED_MESSAGE = "RR_CRAFTING_CHANGED"
Crafting.CHANGED_MESSAGE = CHANGED_MESSAGE

-- Mining si apre con Smelting: e' quella la finestra dei craft.
local OPEN_SPELL_ALIAS = { ["Mining"] = 2656 }

-- Gli stati di Plan: cosa puo' fare il bottone.
Crafting.READY = "ready"            -- c'e' un craft da lanciare
Crafting.OPEN = "open"              -- prima va aperto un mestiere
Crafting.MATERIALS = "materials"    -- il mestiere e' aperto, mancano i materiali
Crafting.REQUIRES = "requires"      -- il mestiere e' aperto, manca un attrezzo o un posto (Loom, Anvil)
Crafting.NOTHING = "nothing"        -- niente che questo personaggio sappia fare
Crafting.EMPTY = "empty"            -- niente da fare

-- Quanto aspettare dopo l'ultimo pezzo prima di chiudere, e per quanto un clic
-- sul gemello vale come "l'ha aperto l'addon".
local CLOSE_DELAY = 1
local OPENING_SECONDS = 10
-- Ogni quanto si ricontrollano i requisiti col mestiere aperto: avvicinarsi a
-- un Loom non manda eventi, e Blizzard li rilegge a ogni aggiornamento.
local REQUIREMENT_POLL = 1
-- Dopo quanto un craft lanciato che non e' partito si da' per rifiutato.
local START_SECONDS = 1.5

local function store() return Addon.OrderStore end
local function shopping() return Addon.ShoppingList end

-- Le tappe della sessione e della chiusura nel registro di debug, scope
-- "orders": in gioco la finestra del mestiere e' rimasta aperta con un ordine
-- di due mestieri (27/12), e closeNote da solo non sopravvive al /reload.
local function trace(fmt, ...)
    if Addon.Tracef then pcall(Addon.Tracef, Addon, "orders", fmt, ...) end
end

local function pcallValue(fn, ...)
    if type(fn) ~= "function" then return nil end
    local ok, value = pcall(fn, ...)
    if ok then return value end
    return nil
end

local function defaultApi()
    local api = {}
    local function CT() return _G.C_TradeSkillUI end

    -- Il mestiere aperto in cui si puo' craftare: non quello di un altro (un
    -- link, la gilda) e non un artigiano NPC.
    function api.OpenProfession()
        local ct = CT()
        if not ct then return nil end
        if pcallValue(ct.IsTradeSkillLinked) or pcallValue(ct.IsTradeSkillGuild)
            or pcallValue(ct.IsNPCCrafting) then
            return nil
        end
        local info = pcallValue(ct.GetBaseProfessionInfo)
        local name = type(info) == "table" and info.professionName or nil
        if type(name) ~= "string" or name == "" then return nil end
        local data = Addon.Data
        return data and data.GetCanonicalProfession and data:GetCanonicalProfession(name) or name
    end
    function api.Learned(spellID)
        local ct = CT()
        local info = ct and pcallValue(ct.GetRecipeInfo, spellID)
        return type(info) == "table" and info.learned == true
    end
    function api.CraftableCount(spellID)
        local ct = CT()
        return tonumber(ct and pcallValue(ct.GetCraftableCount, spellID)) or 0
    end
    function api.Craft(spellID, count)
        _G.C_TradeSkillUI.CraftRecipe(spellID, count)
    end
    -- Quello che la ricetta vuole oltre ai materiali: un attrezzo in borsa, un
    -- posto vicino (Anvil, Forge, Loom, Moonwell), una zona. { { name, met } },
    -- o nil. Vale solo col mestiere aperto. Senza, CraftRecipe non fa niente e
    -- non dice niente (Truefaith Vestments senza Loom, 27/12).
    function api.Requirements(spellID)
        local ct = CT()
        local list = ct and pcallValue(ct.GetRecipeRequirements, spellID)
        if type(list) ~= "table" then return nil end
        local out = {}
        for _, requirement in ipairs(list) do
            if type(requirement) == "table" and type(requirement.name) == "string" and requirement.name ~= "" then
                out[#out + 1] = { name = requirement.name, met = requirement.met == true,
                    type = tonumber(requirement.type) }
            end
        end
        return out
    end
    function api.IsCasting()
        return _G.UnitCastingInfo and _G.UnitCastingInfo("player") ~= nil or false
    end
    -- Il cursore a mano di un incantamento lanciato senza oggetto.
    function api.IsTargeting()
        return _G.SpellIsTargeting and pcallValue(_G.SpellIsTargeting) == true or false
    end
    function api.InCombat()
        return _G.InCombatLockdown and _G.InCombatLockdown() or false
    end
    function api.PlayerKey()
        local data = Addon.Data
        return data and data.GetPlayerKey and data:GetPlayerKey() or nil
    end
    -- I mestieri di questo personaggio che sanno la ricetta, dal registro: serve
    -- a sapere quale aprire quando non ce n'e' uno aperto.
    function api.KnownBy(recipeKey, me)
        local data = Addon.Data
        local out = {}
        if not (data and data.GetRecipeCrafters) then return out end
        for _, row in ipairs(pcallValue(data.GetRecipeCrafters, data, recipeKey) or {}) do
            if row.memberKey == me and row.profession then out[#out + 1] = row.profession end
        end
        return out
    end
    function api.RecipeInfo(recipeKey, profession)
        local data = Addon.Data
        if not (data and data.GetRecipeDisplayInfo) then return nil end
        local info = pcallValue(data.GetRecipeDisplayInfo, data, recipeKey, profession)
        return type(info) == "table" and info or nil
    end
    -- Il nome dello spell che apre il mestiere, per il bottone protetto. Il nome,
    -- non l'ID: lancia il grado piu' alto che il personaggio conosce.
    function api.OpenSpellName(profession)
        local data = Addon.Data
        local spellID = OPEN_SPELL_ALIAS[profession]
            or (data and data.GetProfessionSpellID and data:GetProfessionSpellID(profession))
        if not spellID then return nil end
        local spell = _G.C_Spell
        local name = spell and pcallValue(spell.GetSpellName, spellID)
        if not name and _G.GetSpellInfo then name = (_G.GetSpellInfo(spellID)) end
        return type(name) == "string" and name or nil
    end
    function api.BagCount(itemID)
        local item = _G.C_Item
        if item and item.GetItemCount then return tonumber(pcallValue(item.GetItemCount, itemID, false)) or 0 end
        return tonumber(_G.GetItemCount and _G.GetItemCount(itemID, false)) or 0
    end
    -- Chiude il mestiere come fa TSM su Forever (TradeSkill.CloseUI).
    function api.CloseProfession()
        local ct = CT()
        if ct and ct.CloseTradeSkill then pcall(ct.CloseTradeSkill) end
    end
    function api.Now()
        return _G.GetTime and _G.GetTime() or 0
    end
    function api.After(seconds, fn)
        local timer = _G.C_Timer
        if timer and timer.After then timer.After(seconds, fn) end
    end
    return api
end

function Crafting:OnInitialize()
    self:GetApi()
end

function Crafting:GetApi()
    self.api = self.api or defaultApi()
    return self.api
end

function Crafting:SetApi(api)
    self.api = api
end

function Crafting:Changed(reason)
    if self.SendMessage then self:SendMessage(CHANGED_MESSAGE, reason) end
end

-- ---------------------------------------------------------------- cosa fare

-- Le cose da craftare, in ordine: gli ordini ricevuti per primi, dal piu'
-- vecchio (qualcuno aspetta), poi la lista. scope: "list", "orders", la chiave
-- di un ordine o una riga della lista (il bottone della riga). Ogni voce:
-- { kind = "order" | "list", recipeKey, remaining (craft), profession,
-- orderKey | entry }. Della lista contano le righe mie e quelle ancora senza
-- artigiano: quelle di un compagno le fa lui.
function Crafting:Targets(scope)
    local out = {}
    local rowScope = type(scope) == "table"
    if scope ~= "list" and not rowScope then
        local orders = {}
        for _, order in ipairs(store():List("in", true)) do
            if store().WORKING[order.status] and (scope == "orders" or scope == nil or scope == order.key) then
                orders[#orders + 1] = order
            end
        end
        table.sort(orders, function(a, b)
            if (a.createdAt or 0) ~= (b.createdAt or 0) then return (a.createdAt or 0) < (b.createdAt or 0) end
            return a.key < b.key
        end)
        for _, order in ipairs(orders) do
            local seen = {}
            for _, line in ipairs(order.lines) do
                local remaining = store():Remaining(order, line.recipeKey)
                if remaining > 0 and not seen[line.recipeKey] then
                    seen[line.recipeKey] = true
                    out[#out + 1] = { kind = "order", orderKey = order.key, recipeKey = line.recipeKey,
                        remaining = remaining }
                end
            end
        end
    end
    if scope == "list" or scope == nil or rowScope then
        local me = self:GetApi().PlayerKey()
        for _, entry in ipairs(shopping():GetEntries()) do
            if (not rowScope or scope == entry) and (entry.crafter == nil or entry.crafter == me) then
                -- Prima i reagenti che mancano e che so fare (SelfParts): i
                -- bolt, poi la veste. Il loro conto lo tengono le borse.
                if entry.crafter == me and shopping().SelfParts then
                    for _, part in ipairs(shopping():SelfParts(entry)) do
                        out[#out + 1] = { kind = "list", entry = entry, recipeKey = part.recipeKey,
                            remaining = part.qty, part = true }
                    end
                end
                out[#out + 1] = { kind = "list", entry = entry, recipeKey = entry.recipeKey,
                    profession = entry.profession, remaining = entry.qty }
            end
        end
    end
    return out
end

-- ---------------------------------------------------------------- di chi sono i materiali

-- I materiali arrivati per un ordine e non ancora usati sono di quell'ordine.
-- Il gioco conta la borsa intera (GetCraftableCount), e senza questo il Craft
-- di un ordine usava i materiali di un altro, che poi restava fermo senza un
-- motivo scritto: la fiala mandata per una Minor Mana Potion e' finita in un
-- Blackmouth Oil la cui fiala doveva metterla l'artigiano (prova del 27/12).
--
-- Per ogni ordine al lavoro: quanti ne servono ancora ai suoi craft, fino a
-- quanti ne sono arrivati. { [orderKey] = { [itemID] = n } }. Quelli che mette
-- l'artigiano (crafterSupplies) non sono di nessun ordine: sono suoi.
function Crafting:Reserved()
    local out = {}
    local S, SL = store(), shopping()
    if not (S and SL and SL.ResolveRecipe) then return out end
    for _, order in ipairs(S:List("in", true)) do
        if S.WORKING[order.status] then
            local need, seen = {}, {}
            local supplies = order.crafterSupplies or {}
            for _, line in ipairs(order.lines) do
                local key = line.recipeKey
                if not seen[key] then
                    seen[key] = true
                    local left = S:Remaining(order, key)
                    local recipe = left > 0 and SL:ResolveRecipe({ recipeKey = key }) or nil
                    for _, reagent in ipairs(recipe and recipe.reagents or {}) do
                        local id = tonumber(reagent.itemID)
                        if id and not supplies[id] then
                            need[id] = (need[id] or 0) + left * math.max(1, tonumber(reagent.count) or 1)
                        end
                    end
                end
            end
            local mine = {}
            for id, n in pairs(need) do
                local held = math.min(n, tonumber(order.arrived and order.arrived[id]) or 0)
                if held > 0 then mine[id] = held end
            end
            if next(mine) then out[order.key] = mine end
        end
    end
    return out
end

-- Quanti itemID restano in borsa per chi non e' l'ordine exceptKey (nil: per
-- tutti gli altri usi): la borsa meno quello che e' degli altri ordini.
function Crafting:FreeCount(itemID, exceptKey, reserved)
    reserved = reserved or self:Reserved()
    local taken = 0
    for key, items in pairs(reserved) do
        if key ~= exceptKey then taken = taken + (items[itemID] or 0) end
    end
    return math.max(0, self:GetApi().BagCount(itemID) - taken)
end

-- Quante volte si fa la ricetta di target senza toccare i materiali degli
-- altri ordini, e il materiale che ferma; nil se la ricetta non si conosce
-- (allora decide il gioco da solo).
function Crafting:AllowedCrafts(target, reserved)
    local SL = shopping()
    local recipe = SL and SL.ResolveRecipe and SL:ResolveRecipe({ recipeKey = target.recipeKey,
        profession = target.profession })
    if not recipe then return nil end
    local exceptKey = target.kind == "order" and target.orderKey or nil
    local best, stop
    for _, reagent in ipairs(recipe.reagents or {}) do
        local id = tonumber(reagent.itemID)
        if id then
            local n = math.floor(self:FreeCount(id, exceptKey, reserved) / math.max(1, tonumber(reagent.count) or 1))
            if best == nil or n < best then best, stop = n, id end
        end
    end
    return best, stop
end

-- I materiali di un ordine ricevuto, dal lato di chi crafta, per la riga:
--   missing   arrivati per lui e non piu' in borsa (usati da un altro craft,
--             venduti...): senza, non si crafta e non si rifiuta
--   supplies  quelli che mette l'artigiano per i craft che mancano
--   short     quanti di quelli non ha, fuori da quelli degli altri ordini
-- Ognuno { [itemID] = n } o nil.
function Crafting:SupplyState(order, reserved)
    local S, SL = store(), shopping()
    if not (order and S and SL and SL.ResolveRecipe) then return {} end
    reserved = reserved or self:Reserved()
    local out = {}
    for id, held in pairs(reserved[order.key] or {}) do
        local free = self:FreeCount(id, order.key, reserved)
        if free < held then
            out.missing = out.missing or {}
            out.missing[id] = held - free
        end
    end
    local supplies = order.crafterSupplies or {}
    if next(supplies) then
        local seen = {}
        for _, line in ipairs(order.lines) do
            local key = line.recipeKey
            if not seen[key] then
                seen[key] = true
                local left = S:Remaining(order, key)
                local recipe = left > 0 and SL:ResolveRecipe({ recipeKey = key }) or nil
                for _, reagent in ipairs(recipe and recipe.reagents or {}) do
                    local id = tonumber(reagent.itemID)
                    if id and supplies[id] then
                        out.supplies = out.supplies or {}
                        out.supplies[id] = (out.supplies[id] or 0) + left * math.max(1, tonumber(reagent.count) or 1)
                    end
                end
            end
        end
        for id, need in pairs(out.supplies or {}) do
            local free = self:FreeCount(id, order.key, reserved)
            if free < need then
                out.short = out.short or {}
                out.short[id] = need - free
            end
        end
    end
    return out
end

-- Cosa puo' fare il bottone adesso: { state, target, count, profession, label }.
-- Il primo craft pronto vince; senza, il primo mestiere da aprire; senza
-- nemmeno quello, cosa manca.
function Crafting:Plan(scope)
    local api = self:GetApi()
    local targets = self:Targets(scope)
    if #targets == 0 then return { state = Crafting.EMPTY } end
    local open = api.OpenProfession()
    local me = api.PlayerKey()
    local toOpen, short, unknownSpell, reserved
    for _, target in ipairs(targets) do
        local info = api.RecipeInfo(target.recipeKey, target.profession)
        local spellID = info and tonumber(info.spellID)
        target.info, target.spellID = info, spellID
        target.label = info and info.label or ("recipe " .. tostring(target.recipeKey))
        if not spellID or spellID <= 0 then
            unknownSpell = unknownSpell or target
        else
            local profession = target.profession or (info and info.professionName)
            local known = api.KnownBy(target.recipeKey, me)
            local mine = false
            for _, name in ipairs(known) do
                if not profession or name == profession then mine = true; profession = name end
            end
            target.profession = profession
            if open and profession == open and api.Learned(spellID) then
                local unmet = self:CheckRequirements(spellID)
                if #unmet > 0 then
                    target.unmet = unmet
                    short = short or target
                else
                    local craftable = api.CraftableCount(spellID)
                    if craftable > 0 then
                        -- Il gioco conta la borsa intera: i materiali degli altri
                        -- ordini restano a loro.
                        reserved = reserved or self:Reserved()
                        local allowed, stop = self:AllowedCrafts(target, reserved)
                        if allowed and allowed < craftable then
                            craftable = allowed
                            if allowed == 0 then target.held = stop end
                        end
                    end
                    if craftable > 0 then
                        return { state = Crafting.READY, target = target, count = math.min(target.remaining, craftable),
                            profession = profession, label = target.label }
                    end
                    short = short or target
                end
            elseif mine and profession ~= open then
                toOpen = toOpen or target
            end
        end
    end
    if toOpen then
        return { state = Crafting.OPEN, target = toOpen, profession = toOpen.profession,
            openSpell = api.OpenSpellName(toOpen.profession), label = toOpen.label }
    end
    if short and short.unmet then
        return { state = Crafting.REQUIRES, target = short, profession = short.profession, label = short.label,
            requires = short.unmet }
    end
    if short then
        return { state = Crafting.MATERIALS, target = short, profession = short.profession, label = short.label,
            held = short.held }
    end
    return { state = Crafting.NOTHING, target = unknownSpell or targets[1] }
end

-- Lancia il prossimo craft. Restituisce true e il piano, o false e il motivo:
-- "combat", "casting", o lo stato del piano che non e' READY.
function Crafting:CraftNext(scope)
    local api = self:GetApi()
    if api.InCombat() then return false, "combat" end
    if api.IsCasting() then return false, "casting" end
    local plan = self:Plan(scope)
    if plan.state ~= Crafting.READY then return false, plan.state, plan end
    local target = plan.target
    self.session = { spellID = target.spellID, target = target, left = plan.count }
    trace("craft-start spell=%s count=%s profession=%s openedHere=%s", tostring(target.spellID),
        tostring(plan.count), tostring(plan.profession), tostring(self.openedHere))
    if target.info and target.info.directEnchant then
        -- Un incantamento va su un oggetto. Il Create di Blizzard, senza un
        -- oggetto scelto, chiama CraftRecipe, e il cursore diventa la mano per
        -- cliccarlo (l'utente, 27/12: "dovrebbe comparire la manina"): cosi'
        -- anche qui. Niente OpenRecipe per sceglierla nella finestra: su
        -- Forever chiude il mestiere aperto (registro, 27/12 02:18), e il
        -- lancio dopo non trovava piu' niente.
        self.session.left = 1
        local session = self.session
        if pcall(api.Craft, target.spellID, 1) and api.After then
            api.After(START_SECONDS, function() self:CheckStarted(session) end)
        end
        self:Changed("select")
        return true, "enchant", plan
    end
    local ok = pcall(api.Craft, target.spellID, plan.count)
    if not ok then
        self.session = nil
        return false, "failed", plan
    end
    local session = self.session
    if api.After then api.After(START_SECONDS, function() self:CheckStarted(session) end) end
    self:Changed("start")
    return true, Crafting.READY, plan
end

-- Un craft lanciato che non e' partito: CraftRecipe non da' errori, e un
-- requisito mancato o un rifiuto del gioco lasciavano "Crafting 1 ..." e
-- nient'altro. Lo si dice, e la sessione finisce: il prossimo clic riprova.
-- Gli attrezzi in borsa (Totem: i rod dell'incantatore, i martelli) non
-- fermano il bottone: un Runed Arcanite Rod vale per una ricetta che chiede il
-- Truesilver, e l'addon la dava per impossibile (27/12). Decide il lancio, e
-- se non parte CheckStarted lo dice. Fermano i posti (SpellFocus: Loom,
-- Anvil) e le zone (Area).
local TOTEM = 1
local function blocks(requirement)
    return requirement.type ~= TOTEM
end

function Crafting:CheckStarted(session)
    if self.session ~= session or session.started then return end
    local api = self:GetApi()
    local targeting = api.IsTargeting and api.IsTargeting()
    if api.IsCasting() or targeting then
        trace("started-check spell=%s casting=%s targeting=%s", tostring(session.spellID),
            tostring(api.IsCasting()), tostring(targeting))
        return
    end
    trace("no-cast spell=%s", tostring(session.spellID))
    local target = session.target
    -- Un incantamento resta scelto nella finestra: lanciato da li', conta.
    if not (target and target.info and target.info.directEnchant) then self.session = nil end
    local unmet = {}
    if target and target.profession and api.OpenProfession() == target.profession then
        unmet = self:CheckRequirements(session.spellID)
        -- Il lancio non e' partito: qui anche l'attrezzo che manca e' un indizio.
        for _, requirement in ipairs(api.Requirements and api.Requirements(session.spellID) or {}) do
            if not blocks(requirement) and not requirement.met then unmet[#unmet + 1] = requirement.name end
        end
    end
    self.refusal = { label = target and target.label, requires = #unmet > 0 and unmet or nil }
    self:Changed("no-cast")
end

-- ---------------------------------------------------------------- i requisiti

-- I nomi dei requisiti visti, per ricetta: dicono "Requires Loom" anche a
-- mestiere chiuso. Nel salvataggio degli ordini, dell'account: sono della
-- ricetta, non del personaggio. Solo locali, il sync non li vede.
local function requirementCache()
    local db = _G.RecipeRegistryOrdersDB
    if type(db) ~= "table" then return nil end
    if type(db.requirements) ~= "table" then db.requirements = {} end
    return db.requirements
end

local function unmetSignature(list)
    local unmet = {}
    for _, requirement in ipairs(list or {}) do
        if blocks(requirement) and not requirement.met then unmet[#unmet + 1] = requirement.name end
    end
    return table.concat(unmet, ", "), unmet
end

-- Col mestiere della ricetta aperto: cosa manca adesso, e tutti i nomi. Li
-- ricorda, e se ce n'e' qualcuno li tiene d'occhio finche' il mestiere resta
-- aperto.
function Crafting:CheckRequirements(spellID)
    local api = self:GetApi()
    local list = api.Requirements and api.Requirements(spellID)
    if type(list) ~= "table" then return {}, {} end
    local names = {}
    for _, requirement in ipairs(list) do
        if blocks(requirement) then names[#names + 1] = requirement.name end
    end
    local cache = requirementCache()
    if cache then cache[spellID] = #names > 0 and names or nil end
    local signature, unmet = unmetSignature(list)
    if #names > 0 then self:WatchRequirements(spellID, signature) end
    return unmet, names
end

-- I requisiti di una ricetta per chi la mostra: { names, unmet, live }. live:
-- letti adesso dal mestiere aperto, e unmet dice cosa manca; senza, i nomi
-- visti l'ultima volta e unmet nil. nil se non se ne conosce nessuno.
function Crafting:RequirementState(spellID, profession)
    spellID = tonumber(spellID)
    if not spellID then return nil end
    local api = self:GetApi()
    if profession and api.OpenProfession() == profession and api.Learned(spellID) then
        local unmet, names = self:CheckRequirements(spellID)
        if #names == 0 then return nil end
        return { names = names, unmet = unmet, live = true }
    end
    local cache = requirementCache()
    local names = cache and cache[spellID]
    if type(names) ~= "table" or #names == 0 then return nil end
    return { names = names, live = false }
end

-- I nomi visti l'ultima volta per la ricetta, senza chiedere al gioco: per
-- chi la mostra a mestiere chiuso. nil se non se ne conosce nessuno.
function Crafting:KnownRequirements(spellID)
    local cache = requirementCache()
    local names = cache and cache[tonumber(spellID)]
    if type(names) ~= "table" or #names == 0 then return nil end
    return names
end

function Crafting:WatchRequirements(spellID, signature)
    self.watch = self.watch or {}
    self.watch[spellID] = signature
    if self.watching then return end
    local api = self:GetApi()
    if not (api.After and api.Requirements) then return end
    self.watching = true
    local function tick()
        if not next(self.watch or {}) or not api.OpenProfession() then
            self.watching, self.watch = nil, nil
            return
        end
        local changed = false
        for id, before in pairs(self.watch) do
            local now = unmetSignature(api.Requirements(id))
            if now ~= before then
                self.watch[id] = now
                changed = true
            end
        end
        if changed then self:Changed("requirement") end
        api.After(REQUIREMENT_POLL, tick)
    end
    api.After(REQUIREMENT_POLL, tick)
end

-- ---------------------------------------------------------------- il conto

local function stillListed(entry)
    for _, candidate in ipairs(shopping():GetEntries()) do
        if candidate == entry then return true end
    end
    return false
end

-- Un craft della serie lanciata da qui, a chi l'ha chiesto. false se non c'e'
-- piu' (l'ordine e' a posto, la riga e' stata tolta): allora va come uno
-- lanciato da altrove.
function Crafting:CountSessionCraft(target)
    if target.kind == "order" then
        if store():Remaining(store():GetOrder(target.orderKey), target.recipeKey) > 0 then
            store():RecordCraft(target.orderKey, target.recipeKey, 1)
            self:Changed("crafted")
            return true
        end
    elseif target.kind == "list" and target.part then
        -- Un reagente fatto per la riga: la riga non cala, il pezzo e' in borsa
        -- e la scomposizione si rifa' da li'.
        self:Changed("crafted")
        return true
    elseif target.kind == "list" and stillListed(target.entry) then
        shopping():SetQuantity(target.entry, target.entry.qty - 1)
        self:Changed("crafted")
        return true
    end
    return false
end

-- Un craft finito: a chi va.
function Crafting:OnCrafted(spellID)
    spellID = tonumber(spellID)
    if not spellID then return end
    local session = self.session
    if session and session.spellID == spellID then
        trace("crafted spell=%d left=%d", spellID, session.left - 1)
        session.left = session.left - 1
        if session.left <= 0 then self.session = nil end
        local counted = self:CountSessionCraft(session.target)
        if session.left <= 0 then self:ScheduleClose(session) end
        if counted then return end
    end
    -- Lanciato da altrove, o oltre quanto chiesto: all'ordine che aspetta da
    -- piu' tempo. Questo evento scatta per ogni spell del giocatore, anche in
    -- combattimento: prima si guarda se e' la ricetta di un ordine, da una
    -- tabella che si rifa' solo quando gli ordini cambiano.
    if not self:OrderSpells()[spellID] then return end
    for _, target in ipairs(self:Targets("orders")) do
        local info = self:GetApi().RecipeInfo(target.recipeKey, nil)
        if info and tonumber(info.spellID) == spellID then
            trace("crafted-outside-session spell=%d order=%s", spellID, tostring(target.orderKey))
            store():RecordCraft(target.orderKey, target.recipeKey, 1)
            self:Changed("crafted")
            -- Anche finito cosi' (la serie del bottone interrotta e ripresa
            -- dalla finestra di Blizzard) il mestiere aperto dal gemello si
            -- richiude: CloseIfDone non lo fa se c'e' altro di pronto.
            target.info = info
            if not self.session then self:ScheduleClose({ target = target }) end
            return
        end
    end
end

-- Gli spell delle ricette che gli ordini ricevuti aspettano ancora.
function Crafting:OrderSpells()
    if not self.orderSpells then
        local set = {}
        for _, target in ipairs(self:Targets("orders")) do
            local info = self:GetApi().RecipeInfo(target.recipeKey, nil)
            local id = info and tonumber(info.spellID)
            if id then set[id] = true end
        end
        self.orderSpells = set
    end
    return self.orderSpells
end

function Crafting:OnOrdersChanged()
    self.orderSpells = nil
    self:Changed("orders")
end

-- ---------------------------------------------------------------- la finestra

-- Il clic sul gemello che apre profession (UI/CraftButton.lua).
function Crafting:NoteOpening(profession)
    local api = self:GetApi()
    local now = api.Now and api.Now() or 0
    self.opening = { profession = profession, at = now }
    trace("note-opening profession=%s", tostring(profession))
    -- Se TRADE_SKILL_SHOW e' arrivato appena prima del segno, vale lo stesso.
    if self.shownAt and now - self.shownAt <= 1 and api.OpenProfession() == profession then
        self.opening = nil
        self.openedHere = profession
    end
end

-- Il mestiere si apre: e' quello appena chiesto dal gemello? Un mestiere
-- diverso, aperto a mano, toglie il segno.
function Crafting:OnTradeSkillShow()
    local api = self:GetApi()
    local opening = self.opening
    self.opening = nil
    local now = api.Now and api.Now() or 0
    self.shownAt = now
    if opening and now - opening.at <= OPENING_SECONDS then
        self.openedHere = opening.profession
    else
        local open = api.OpenProfession()
        if open and open ~= self.openedHere then self.openedHere = nil end
    end
    trace("trade-skill-show open=%s openedHere=%s", tostring(api.OpenProfession()), tostring(self.openedHere))
    self:Changed("trade-skill")
end

-- Finita una serie, fra un attimo si guarda se chiudere. Un incantamento no:
-- si lancia dalla finestra, sull'oggetto scelto li'.
-- Perche' l'ultima volta il mestiere e' rimasto aperto, o e' stato chiuso:
-- in gioco si legge con /dump RecipeRegistry.Crafting.closeNote.
function Crafting:NoteClose(result, detail)
    local api = self:GetApi()
    self.closeNote = { result = result, detail = detail, at = api.Now and api.Now() or 0 }
    trace("close %s%s", result, detail and (" (" .. detail .. ")") or "")
    return result == "closed"
end

function Crafting:ScheduleClose(session)
    if not self.openedHere then return self:NoteClose("not opened by the addon") end
    local target = session and session.target
    if target and target.info and target.info.directEnchant then return self:NoteClose("enchant") end
    local api = self:GetApi()
    if api.After then api.After(CLOSE_DELAY, function() self:CloseIfDone() end) end
end

-- Chiude il mestiere se l'ha aperto l'addon, nessuna serie e' in corso e non
-- c'e' altro di pronto in quel mestiere. true se l'ha chiuso.
function Crafting:CloseIfDone()
    local api = self:GetApi()
    local here = self.openedHere
    if not here then return self:NoteClose("not opened by the addon") end
    if self.session then return self:NoteClose("a series is running") end
    if api.OpenProfession() ~= here then
        self.openedHere = nil
        return self:NoteClose("another profession is open")
    end
    if api.InCombat() or api.IsCasting() then return self:NoteClose("casting or in combat") end
    local plan = self:Plan(nil)
    if plan.state == Crafting.READY then
        return self:NoteClose("something else is ready", tostring(plan.label) .. " x" .. tostring(plan.count))
    end
    self.openedHere = nil
    if api.CloseProfession then api.CloseProfession() end
    return self:NoteClose("closed")
end

function Crafting:EndSession(spellID, why)
    if self.session and (spellID == nil or self.session.spellID == tonumber(spellID)) then
        trace("session-end spell=%s why=%s left=%s", tostring(spellID), tostring(why), tostring(self.session.left))
        self.session = nil
        self:Changed("stopped")
    end
end

-- ---------------------------------------------------------------- consegna

-- Senza quello che e' gia' passato di mano in uno scambio (OrderStore:AddHanded).
local function withoutHanded(order, items)
    for itemID, count in pairs(order.handed or {}) do
        if items[itemID] then
            local left = items[itemID] - count
            items[itemID] = left > 0 and left or nil
        end
    end
    return items
end

-- Cosa spedire per un ordine ricevuto: l'oggetto di ogni ricetta, per i craft
-- ordinati e quanti pezzi ne fa uno (il minimo, se varia). nil e la ricetta se
-- una non produce un oggetto: quella si consegna con uno scambio. Le righe
-- "part" no: sono reagenti fatti per le altre righe, e sono gia' dentro i
-- loro oggetti.
function Crafting:DeliveryItems(order)
    local items = {}
    for _, line in ipairs(order.lines) do
        if not line.part then
            local info = self:GetApi().RecipeInfo(line.recipeKey, nil)
            local itemID = info and tonumber(info.createdItemID)
            if not itemID or itemID <= 0 then return nil, line.recipeKey end
            local each = math.max(1, tonumber(info.numCreated) or 1)
            items[itemID] = (items[itemID] or 0) + line.qty * each
        end
    end
    return withoutHanded(order, items)
end

-- Un ordine ricevuto, visto da uno scambio con chi l'ha fatto (TradeFill):
--   items     i pezzi ancora da dare, id -> n
--   enchants  quello che si fa nello scambio, sull'oggetto dell'altro:
--             { { recipeKey, spellID, label, left = quanti ne mancano } }
--   crafted   true se le righe che fanno un oggetto sono tutte craftate
function Crafting:TradePieces(order)
    local items, enchants, crafted = {}, {}, true
    for _, line in ipairs(order.lines) do
        if not line.part then
            local info = self:GetApi().RecipeInfo(line.recipeKey, nil)
            local itemID = info and tonumber(info.createdItemID)
            local left = store():Remaining(order, line.recipeKey)
            if itemID and itemID > 0 and not info.directEnchant then
                items[itemID] = (items[itemID] or 0) + line.qty * math.max(1, tonumber(info.numCreated) or 1)
                if left > 0 then crafted = false end
            elseif left > 0 then
                enchants[#enchants + 1] = { recipeKey = line.recipeKey, spellID = info and tonumber(info.spellID),
                    label = info and info.label or "a craft", left = left }
            end
        end
    end
    return withoutHanded(order, items), enchants, crafted
end

-- Un incantamento dato in uno scambio andato a buon fine: va all'ordine di
-- quella persona, e la serie del bottone Craft, se l'ha lanciato lei, cala.
function Crafting:CountTraded(spellID, orderKey, recipeKey)
    local session = self.session
    if session and session.spellID == spellID then
        session.left = session.left - 1
        if session.left <= 0 then self.session = nil end
    end
    trace("crafted-in-trade spell=%s order=%s", tostring(spellID), tostring(orderKey))
    store():RecordCraft(orderKey, recipeKey, 1)
    self:Changed("crafted")
end

-- Quanto manca nelle borse di items (id -> n): { id = quanti mancano }, o nil
-- se c'e' tutto.
function Crafting:MissingFromBags(items)
    local missing = {}
    for itemID, need in pairs(items or {}) do
        local have = self:GetApi().BagCount(itemID)
        if have < need then missing[itemID] = need - have end
    end
    return next(missing) and missing or nil
end

-- Il risultato dell'ordine e' gia' tutto nelle borse: si puo' spedire o dare,
-- anche se i craft li ha fatti prima, o altrove.
function Crafting:ResultInBags(order)
    local items = order and self:DeliveryItems(order)
    return items ~= nil and next(items) ~= nil and self:MissingFromBags(items) == nil
end

-- Rifiutare rimanda dalle borse quello che e' arrivato. Si puo' finche' non si
-- e' craftato niente (dopo, i materiali sono nei pezzi fatti) e quando quello
-- che e' arrivato e' nelle borse, cioe' preso dalla cassetta. Restituisce
-- true, o false e il motivo: "crafted", "in-mailbox" con { id = quanti
-- mancano }, o quelli di OrderStates.
function Crafting:CanRefuse(order)
    local ok, reason = store():CanRefuse(order)
    if not ok then return false, reason end
    local missing = self:MissingFromBags(order.arrived)
    if missing then return false, "in-mailbox", missing end
    return true
end

-- ---------------------------------------------------------------- consegna in parte

-- Quanti craft ha fatto ogni riga, per posizione. Il registro li conta per
-- ricetta (OrderStore:RecordCraft); quando la stessa ricetta sta su due righe,
-- una "part" e una ordinata, vanno prima a quella che viene prima, la part:
-- e' quella che il Craft fa per prima.
local function doneByLine(order)
    local left, done = {}, {}
    for key, count in pairs(order.crafted or {}) do
        local recipeKey = tonumber(key)
        if recipeKey then left[recipeKey] = (left[recipeKey] or 0) + (tonumber(count) or 0) end
    end
    for index, line in ipairs(order.lines or {}) do
        local key = tonumber(line.recipeKey)
        local d = math.max(0, math.min(line.qty, key and left[key] or 0))
        done[index] = d
        if key then left[key] = (left[key] or 0) - d end
    end
    return done
end

-- L'artigiano non riesce a finire, di solito per un vincolato o un materiale
-- suo che non trova: consegna i pezzi fatti e rimanda i materiali arrivati e
-- non usati (l'utente, 27/12). Prima, dopo il primo craft Refuse spariva e
-- Mail result voleva tutto: l'ordine restava aperto per sempre.
--
-- Cosa e' stato usato si conta dalle ricette del registro, craft per craft.
-- Avanza quello che e' arrivato, piu' i pezzi delle righe "part" (i bolt
-- fatti per le altre righe), meno quanto hanno consumato i craft fatti. I
-- materiali dell'artigiano non tornano: sono suoi.
--
-- Restituisce { items, pieces, back, short, done }, o nil e il motivo:
-- "nothing-crafted"; "no-item" o "no-reagents" con la ricetta; "missing" con
-- i pezzi fatti che non sono in borsa.
--   items  tutto quello che parte: pieces piu' back
--   pieces i pezzi fatti delle righe ordinate
--   back   i materiali che tornano, quanti ce n'e' in borsa
--   short  quelli che dovrebbero tornare e non sono in borsa (ancora in
--          cassetta?): non partono, il bottone lo dice
--   done   i craft per riga, per il marcatore
function Crafting:PartialDelivery(order)
    if not order then return nil, "no-order" end
    local api = self:GetApi()
    local done = doneByLine(order)
    local any = false
    for _, d in ipairs(done) do
        if d > 0 then any = true end
    end
    if not any then return nil, "nothing-crafted" end

    local pieces, made, used = {}, {}, {}
    for index, line in ipairs(order.lines) do
        local d = done[index]
        if d > 0 then
            local info = api.RecipeInfo(line.recipeKey, nil)
            local itemID = info and tonumber(info.createdItemID)
            if not itemID or itemID <= 0 then return nil, "no-item", line.recipeKey end
            local each = math.max(1, tonumber(info.numCreated) or 1)
            local into = line.part and made or pieces
            into[itemID] = (into[itemID] or 0) + d * each
            local recipe = shopping() and shopping():ResolveRecipe({ recipeKey = line.recipeKey })
            if not recipe then return nil, "no-reagents", line.recipeKey end
            for _, reagent in ipairs(recipe.reagents) do
                local id = tonumber(reagent.itemID)
                if id then used[id] = (used[id] or 0) + d * math.max(1, tonumber(reagent.count) or 1) end
            end
        end
    end
    withoutHanded(order, pieces)
    local missing = self:MissingFromBags(pieces)
    if missing then return nil, "missing", missing end

    local pool, back, short = {}, {}, {}
    for id, n in pairs(order.arrived or {}) do pool[id] = (pool[id] or 0) + n end
    for id, n in pairs(made) do pool[id] = (pool[id] or 0) + n end
    for id, n in pairs(pool) do
        local left = n - (used[id] or 0)
        if left > 0 then
            local free = api.BagCount(id) - (pieces[id] or 0)
            local send = math.max(0, math.min(left, free))
            if send > 0 then back[id] = send end
            if send < left then short[id] = left - send end
        end
    end
    local items = {}
    for id, n in pairs(pieces) do items[id] = n end
    for id, n in pairs(back) do items[id] = (items[id] or 0) + n end
    return { items = items, pieces = pieces, back = back, short = short, done = done }
end

-- Mette in coda la consegna in parte. true e il piano, o false e il motivo
-- (quelli di PartialDelivery e di OrderStore:Deliver).
function Crafting:DeliverPartial(orderKey)
    local order = store():GetOrder(orderKey)
    local plan, reason, detail = self:PartialDelivery(order)
    if not plan then return false, reason, detail end
    local ok, why = store():Deliver(orderKey, plan.items, plan.done)
    if not ok then return false, why end
    return true, nil, plan
end

-- Mette in coda la consegna, se nelle borse c'e' tutto. Restituisce true, o
-- false e il motivo ("missing" con { itemID = quanti mancano }, "no-item", e
-- quelli di OrderStore:Deliver).
function Crafting:Deliver(orderKey)
    local order = store():GetOrder(orderKey)
    if not order then return false, "no-order" end
    local items, recipeKey = self:DeliveryItems(order)
    if not items then return false, "no-item", recipeKey end
    local missing = self:MissingFromBags(items)
    if missing then return false, "missing", missing end
    return store():Deliver(orderKey, items)
end

-- ---------------------------------------------------------------- eventi

function Crafting:OnEnable()
    self:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED", "OnSpellSucceeded")
    pcall(self.RegisterEvent, self, "UNIT_SPELLCAST_START", "OnSpellStart")
    for _, event in ipairs({ "UNIT_SPELLCAST_INTERRUPTED", "UNIT_SPELLCAST_FAILED", "UNIT_SPELLCAST_FAILED_QUIET" }) do
        pcall(self.RegisterEvent, self, event, "OnSpellStopped")
    end
    pcall(self.RegisterEvent, self, "TRADE_SKILL_SHOW", "OnTradeSkillShow")
    for _, event in ipairs({ "TRADE_SKILL_LIST_UPDATE", "BAG_UPDATE_DELAYED" }) do
        pcall(self.RegisterEvent, self, event, "OnTradeSkillChanged")
    end
    pcall(self.RegisterEvent, self, "TRADE_SKILL_CLOSE", "OnTradeSkillClosed")
    if self.RegisterMessage then
        self:RegisterMessage(Addon.OrderStore.CHANGED_MESSAGE, "OnOrdersChanged")
        self:RegisterMessage(Addon.ShoppingList.CHANGED_MESSAGE or "RR_SHOPPING_LIST_CHANGED", "OnTradeSkillChanged")
    end
end

function Crafting:OnSpellSucceeded(_, unit, _, spellID)
    if unit ~= "player" then return end
    if self.session and self.session.spellID == tonumber(spellID) then self.session.started = true end
    -- Un incantamento lanciato sull'oggetto di uno scambio e' fatto solo quando
    -- lo scambio va: lo conta TradeFill, e se salta non lo conta nessuno.
    if Addon.TradeFill and Addon.TradeFill:HoldCast(tonumber(spellID)) then return end
    self:OnCrafted(spellID)
end

function Crafting:OnSpellStart(_, unit, _, spellID)
    if unit ~= "player" then return end
    if self.session and self.session.spellID == tonumber(spellID) then self.session.started = true end
end

function Crafting:OnSpellStopped(event, unit, _, spellID)
    if unit ~= "player" then return end
    -- Un incantamento non ancora lanciato non si ferma qui: la mano puo'
    -- tornare, o lo si lancia dalla finestra del mestiere.
    local session = self.session
    if session and session.target and session.target.info and session.target.info.directEnchant then return end
    self:EndSession(spellID, event)
end

function Crafting:OnTradeSkillChanged()
    self:Changed("trade-skill")
end

function Crafting:OnTradeSkillClosed()
    local api = self:GetApi()
    local targeting = api.IsTargeting and api.IsTargeting()
    trace("trade-skill-close openedHere=%s session=%s targeting=%s", tostring(self.openedHere),
        tostring(self.session ~= nil), tostring(targeting))
    self.openedHere = nil
    self.watch = nil
    -- Un incantamento lanciato senza oggetto puo' chiudere il mestiere mentre
    -- la mano aspetta l'oggetto: la sessione resta, e conta quando va a segno.
    local session = self.session
    if not (session and session.target and session.target.info and session.target.info.directEnchant) then
        self:EndSession(nil, "trade-skill-close")
    end
    self:Changed("trade-skill")
end
