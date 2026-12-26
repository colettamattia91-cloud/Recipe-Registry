local Addon = _G.RecipeRegistry

-- Il conto della lista della spesa, senza una sola chiamata al gioco.
--
-- Qui dentro ci sono solo numeri: cosa serve per le ricette in lista, quanto ne
-- manca dato quello che si ha, e le due forme in cui si porta all'asta -- i
-- termini di Auctionator e la stringa di TSM. Chi chiede quanti ne hai, come si
-- chiama un oggetto o se e' vincolato passa una funzione; cosi' il conto si
-- prova senza un client, e il client si cambia senza toccare il conto.
--
-- La quantita' di una voce in lista e' un numero di CRAFT, non di oggetti: e'
-- la stessa unita' del bottone "Search" di Auctionator e della coda di TSM, ed
-- e' l'unica che non cambia significato con le ricette che producono piu' di un
-- pezzo per volta.
local Planner = {}
Addon.ShoppingPlanner = Planner

local floor, max = math.floor, math.max

local function positiveInteger(value)
    local n = tonumber(value)
    if not n or n ~= n then return 0 end
    n = floor(n)
    return n > 0 and n or 0
end
Planner.PositiveInteger = positiveInteger

-- Quanto prende un reagente: count a craft per i craft della voce, o total
-- se c'e'. total e' per i materiali di un reagente che fa l'artigiano
-- (ConvertReagent): i craft di quel reagente si arrotondano, e il conto non e'
-- piu' una quantita' per craft.
local function reagentAmount(reagent, crafts)
    if reagent.total ~= nil then return positiveInteger(reagent.total) end
    return positiveInteger(reagent.count or 1) * crafts
end

-- Un reagente che l'artigiano fa da se' con i materiali che gli mando: amount
-- pezzi, con una ricetta che ne fa numCreated a craft. Restituisce i craft, per
-- eccesso, e i materiali di base, { { itemID, amount } }. Esempio dell'utente
-- (26/12): 8 Bolt of Runecloth a Flask, 3 Flask: 24 bolt, 24 craft da 4
-- Runecloth, 96 Runecloth.
function Planner.ConvertReagent(amount, recipe)
    amount = positiveInteger(amount)
    local each = max(1, positiveInteger(recipe and recipe.numCreated or 1))
    local crafts = math.ceil(amount / each)
    local base = {}
    for _, reagent in ipairs(recipe and recipe.reagents or {}) do
        local itemID = tonumber(reagent.itemID)
        local n = positiveInteger(reagent.count or 1) * crafts
        if itemID and n > 0 then base[#base + 1] = { itemID = itemID, amount = n } end
    end
    return crafts, base
end

-- entries: le voci della lista, { recipeKey, profession, qty }.
-- resolve(entry): la ricetta, { reagents = { { itemID, count } } }, o nil se il
-- registro non la conosce. Un reagente puo' dire total al posto di count
-- (reagentAmount), e via, l'oggetto che l'artigiano ne fa.
--
-- Restituisce i materiali nell'ordine in cui compaiono la prima volta, ognuno
-- con need (il totale) e uses (quanto ne prende ogni voce), e le voci che non si
-- sono potute risolvere, perche' la UI le dica invece di contarle zero.
function Planner.Aggregate(entries, resolve)
    local byItem, materials, unresolved = {}, {}, {}
    for _, entry in ipairs(entries or {}) do
        local crafts = positiveInteger(entry.qty)
        if crafts > 0 then
            local recipe = resolve(entry)
            if not recipe then
                unresolved[#unresolved + 1] = entry
            else
                for _, reagent in ipairs(recipe.reagents or {}) do
                    local itemID = tonumber(reagent.itemID)
                    local amount = reagentAmount(reagent, crafts)
                    if itemID and amount > 0 then
                        local material = byItem[itemID]
                        if not material then
                            material = { itemID = itemID, need = 0, uses = {} }
                            byItem[itemID] = material
                            materials[#materials + 1] = material
                        end
                        material.need = material.need + amount
                        material.uses[#material.uses + 1] = { entry = entry, amount = amount, via = reagent.via }
                    end
                end
            end
        end
    end
    return materials, unresolved
end

-- Gli stessi materiali ricetta per ricetta, nell'ordine della lista: chi ha in
-- lista una Mooncloth Bag e una Red Woolen Bag vede quali materiali sono per
-- quale (l'utente, 23/12).
--
-- Borsa, banca e alt si dividono fra le ricette in quell'ordine, come gli stati
-- delle righe (AllocateBags): a ogni ricetta tocca quello che le prime hanno
-- lasciato. have e' quanto le copre la borsa, missing quanto manca in borsa;
-- bank e alts dicono quanto di quel missing si prende da li' senza comprarlo,
-- e sono nil se la fonte non c'e'; buy e' quello che resta da comprare. Sommati sulle ricette, need e missing danno
-- quelli di ApplyInventory.
--
-- resolve(entry) da' { reagents, supplied }: supplied sono i materiali che
-- mette l'artigiano di un compagno. Stanno nel gruppo, per vederli e per
-- cambiare chi li mette, ma non prendono niente da borsa, banca e alt e non
-- contano per covered.
--
-- counts come in ApplyInventory: bags, bank, alts. Restituisce i gruppi
-- { entry, materials = { { itemID, need, have, bank, alts, missing } },
--   supplied = { { itemID, need } }, parts, covered };
-- parts sono i reagenti che fa l'artigiano, come li da' resolve. Una voce che
-- non si risolve, o senza materiali, non fa gruppo.
function Planner.GroupByRecipe(entries, resolve, counts)
    counts = counts or {}
    local left = { bags = {}, bank = {}, alts = {} }
    local function take(pool, itemID, want)
        local fn = counts[pool]
        if not fn then return nil end
        if want <= 0 then return 0 end
        if left[pool][itemID] == nil then
            left[pool][itemID] = max(0, positiveInteger(fn(itemID) or 0))
        end
        local got = want < left[pool][itemID] and want or left[pool][itemID]
        left[pool][itemID] = left[pool][itemID] - got
        return got
    end
    local groups = {}
    for _, entry in ipairs(entries or {}) do
        local crafts = positiveInteger(entry.qty)
        local recipe = crafts > 0 and resolve(entry) or nil
        if recipe then
            local group = { entry = entry, materials = {}, supplied = {}, parts = recipe.parts or {},
                covered = true }
            local function collect(reagents, into)
                local byItem = {}
                for _, reagent in ipairs(reagents or {}) do
                    local itemID = tonumber(reagent.itemID)
                    local amount = reagentAmount(reagent, crafts)
                    if itemID and amount > 0 then
                        local material = byItem[itemID]
                        if not material then
                            material = { itemID = itemID, need = 0 }
                            byItem[itemID] = material
                            into[#into + 1] = material
                        end
                        material.need = material.need + amount
                    end
                end
            end
            collect(recipe.reagents, group.materials)
            collect(recipe.supplied, group.supplied)
            for _, material in ipairs(group.materials) do
                material.have = take("bags", material.itemID, material.need) or 0
                material.missing = material.need - material.have
                material.bank = take("bank", material.itemID, material.missing)
                material.alts = take("alts", material.itemID, material.missing - (material.bank or 0))
                material.buy = material.missing - (material.bank or 0) - (material.alts or 0)
                if material.missing > 0 then group.covered = false end
            end
            if #group.materials > 0 or #group.supplied > 0 or #group.parts > 0 then
                groups[#groups + 1] = group
            end
        end
    end
    return groups
end

-- Quanto serve di ogni oggetto, per una consultazione veloce (il tooltip).
function Planner.NeedByItem(materials)
    local out = {}
    for _, material in ipairs(materials or {}) do
        out[material.itemID] = material.need
    end
    return out
end

-- counts.bags(itemID): quanti ne ha il personaggio in borsa, borsa dei
-- reagenti compresa.
-- counts.bank(itemID): quanti nella sua banca, o nil se non si sa.
-- counts.alts(itemID): quanti ne hanno gli altri personaggi, o nil se non c'e'
-- una fonte; allora la colonna non esiste e non vale zero.
--
-- Conta solo la borsa: da li' si crafta e da li' partono i materiali di un
-- ordine. Banca e alt si mostrano e non si contano: finche' non sono in borsa
-- non si usano, e un "ok" che li contava faceva credere pronta una lista che
-- non lo era (l'utente, 23/12). Le loro colonne restano per sapere, prima di
-- comprare, che basta passare in banca o fare un trasferimento.
function Planner.ApplyInventory(materials, counts)
    counts = counts or {}
    for _, material in ipairs(materials or {}) do
        material.have = max(0, positiveInteger(counts.bags and counts.bags(material.itemID) or 0))
        material.bank = counts.bank and max(0, positiveInteger(counts.bank(material.itemID) or 0)) or nil
        material.alts = counts.alts and max(0, positiveInteger(counts.alts(material.itemID) or 0)) or nil
        material.missing = max(0, material.need - material.have)
        material.buy = max(0, material.missing - (material.bank or 0) - (material.alts or 0))
    end
    return materials
end

-- Quanto va comprato davvero: quello che manca in borsa e che banca e alt non
-- coprono (l'utente, 26/12: quello che ho in banca non va cercato all'asta ne'
-- pagato nel conto). Un materiale fatto a mano, senza buy, vale missing.
local function toBuy(material)
    return material.buy or material.missing or 0
end
Planner.ToBuy = toBuy

-- Gli oggetti da cercare all'asta: quelli da comprare (toBuy) e che all'asta
-- si trovano. searchable(material) dice no per i vincolati e per quelli che il
-- venditore vende a meno.
local function searchableMissing(materials, searchable)
    local out = {}
    for _, material in ipairs(materials or {}) do
        if toBuy(material) > 0 and (not searchable or searchable(material)) then
            out[#out + 1] = material
        end
    end
    return out
end
Planner.SearchableMissing = searchableMissing

-- La ricerca di TSM accetta piu' filtri separati da ";", e ognuno puo' essere
-- un oggetto con la quantita' massima da comprare: i:13464/x28. Verificato sul
-- parser di TSM 4.15 (ItemFilter, "^x(%d+)$"; FilterSearch divide sul ";").
-- Con l'ID non serve il nome, e la ricerca e' esatta da sola.
function Planner.TSMString(materials, searchable)
    local parts = {}
    for _, material in ipairs(searchableMissing(materials, searchable)) do
        parts[#parts + 1] = string.format("i:%d/x%d", material.itemID, toBuy(material))
    end
    return table.concat(parts, ";")
end

-- I termini di Auctionator.API.v1.MultiSearchAdvanced: per nome, esatti, con
-- la quantita' che manca. Auctionator cerca per nome, quindi un oggetto di cui
-- il client non ha ancora il nome non si puo' cercare: torna fra i saltati, e
-- chi chiama riprova quando il nome arriva.
--
-- Auctionator rifiuta i termini con ";" o "^", o fra virgolette: un nome cosi'
-- finisce fra i saltati invece di far fallire tutta la ricerca.
function Planner.AuctionatorTerms(materials, nameOf, searchable)
    local terms, skipped = {}, {}
    for _, material in ipairs(searchableMissing(materials, searchable)) do
        local name = nameOf(material.itemID)
        if type(name) ~= "string" or name == "" or name:find("[;^\"]") then
            skipped[#skipped + 1] = material
        else
            terms[#terms + 1] = { searchString = name, isExact = true, quantity = toBuy(material) }
        end
    end
    return terms, skipped
end

-- Il costo di quello da comprare: unitCost(material) e' il prezzo di un pezzo,
-- o nil. Un oggetto senza prezzo non rende il totale ignoto: si somma il resto
-- e si dice quanti mancano, come fa Market per il costo di una ricetta.
function Planner.MissingCost(materials, unitCost)
    local total, unpriced = 0, 0
    for _, material in ipairs(materials or {}) do
        if toBuy(material) > 0 then
            local price = unitCost(material)
            if price then
                total = total + price * toBuy(material)
            else
                unpriced = unpriced + 1
            end
        end
    end
    return total, unpriced
end

-- ---------------------------------------------------------------- dalla lista agli ordini

-- Le righe che prendono dalle mie borse, nell'ordine della lista: la mia da
-- craftare, quella di un compagno da spedire. Ognuna prende quello che le serve
-- da quanto resta dopo le righe prima di lei; una riga a cui manca qualcosa non
-- prende niente, cosi' non toglie materiali a quelle dopo.
--
-- rows: { { uses = { [itemID] = n } } }; bagCount(itemID): quanti ne ho in
-- borsa. Per ogni riga { ready, missing = { [itemID] = quanti mancano } }.
function Planner.AllocateBags(rows, bagCount)
    local used, out = {}, {}
    for index, row in ipairs(rows or {}) do
        local missing, short = {}, false
        for itemID, amount in pairs(row.uses or {}) do
            local left = positiveInteger(bagCount(itemID)) - (used[itemID] or 0)
            if left < amount then
                missing[itemID] = amount - max(0, left)
                short = true
            end
        end
        if not short then
            for itemID, amount in pairs(row.uses or {}) do
                used[itemID] = (used[itemID] or 0) + amount
            end
        end
        out[index] = { ready = not short, missing = missing }
    end
    return out
end

-- Le righe pronte per i compagni, in ordini: uno per artigiano, consegna e
-- modo, nell'ordine in cui compaiono, con al massimo maxLines ricette; oltre,
-- un altro ordine allo stesso artigiano. Due righe della stessa ricetta nello
-- stesso ordine si sommano.
--
-- rows: { { crafter, recipient, mode, recipeKey, qty, send = { [id] = n },
-- supplies = { [id] = true } } }. Ogni ordine: { crafter, recipient, mode,
-- rows, lines = { { recipeKey, qty } }, materials, supplies }. Un oggetto che in
-- un ordine mette l'artigiano non parte nemmeno per le altre righe: il
-- marcatore dice chi mette cosa per l'ordine intero.
-- Le righe di un reagente che l'artigiano fa (row.parts) vanno nell'ordine
-- come righe "part": prima delle altre, perche' il suo Craft le faccia per
-- prime, e non si sommano a una riga uguale ordinata per se', perche' quelle
-- non si consegnano (Crafting:DeliveryItems).
local function lineKey(recipeKey, part)
    return tostring(recipeKey) .. (part and ":part" or "")
end

function Planner.GroupOrders(rows, maxLines)
    maxLines = positiveInteger(maxLines)
    if maxLines <= 0 then maxLines = 1 end
    local groups, open = {}, {}
    for _, row in ipairs(rows or {}) do
        local key = tostring(row.crafter) .. "\031" .. tostring(row.recipient or "") .. "\031" .. tostring(row.mode or "mail")
        local group = open[key]
        if group then
            local adds = group.lineOf[lineKey(row.recipeKey)] and 0 or 1
            for _, part in ipairs(row.parts or {}) do
                if not group.lineOf[lineKey(part.recipeKey, true)] then adds = adds + 1 end
            end
            if adds > 0 and #group.lines + adds > maxLines then group = nil end
        end
        if not group then
            group = { crafter = row.crafter, recipient = row.recipient, mode = row.mode or "mail",
                rows = {}, lines = {}, materials = {}, supplies = {}, lineOf = {} }
            groups[#groups + 1] = group
            open[key] = group
        end
        group.rows[#group.rows + 1] = row
        local function addLine(recipeKey, qty, part)
            local lineIndex = group.lineOf[lineKey(recipeKey, part)]
            if lineIndex then
                group.lines[lineIndex].qty = group.lines[lineIndex].qty + qty
            else
                group.lines[#group.lines + 1] = { recipeKey = recipeKey, qty = qty, part = part or nil }
                group.lineOf[lineKey(recipeKey, part)] = #group.lines
            end
        end
        for _, part in ipairs(row.parts or {}) do
            addLine(part.recipeKey, positiveInteger(part.qty), true)
        end
        addLine(row.recipeKey, positiveInteger(row.qty), false)
        for itemID, amount in pairs(row.send or {}) do
            group.materials[itemID] = (group.materials[itemID] or 0) + positiveInteger(amount)
        end
        for itemID in pairs(row.supplies or {}) do group.supplies[itemID] = true end
    end
    for _, group in ipairs(groups) do
        group.lineOf = nil
        for itemID in pairs(group.supplies) do group.materials[itemID] = nil end
        local parts, others = {}, {}
        for _, line in ipairs(group.lines) do
            if line.part then parts[#parts + 1] = line else others[#others + 1] = line end
        end
        for _, line in ipairs(others) do parts[#parts + 1] = line end
        group.lines = parts
    end
    return groups
end

return Planner
