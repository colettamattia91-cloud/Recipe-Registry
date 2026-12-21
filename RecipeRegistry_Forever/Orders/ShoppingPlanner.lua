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

-- entries: le voci della lista, { recipeKey, profession, qty }.
-- resolve(entry): la ricetta, { reagents = { { itemID, count } } }, o nil se il
-- registro non la conosce.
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
                    local amount = positiveInteger(reagent.count or 1) * crafts
                    if itemID and amount > 0 then
                        local material = byItem[itemID]
                        if not material then
                            material = { itemID = itemID, need = 0, uses = {} }
                            byItem[itemID] = material
                            materials[#materials + 1] = material
                        end
                        material.need = material.need + amount
                        material.uses[#material.uses + 1] = { entry = entry, amount = amount }
                    end
                end
            end
        end
    end
    return materials, unresolved
end

-- Quanto serve di ogni oggetto, per una consultazione veloce (il tooltip).
function Planner.NeedByItem(materials)
    local out = {}
    for _, material in ipairs(materials or {}) do
        out[material.itemID] = material.need
    end
    return out
end

-- counts.own(itemID): quanti ne ha il personaggio (borse e banca).
-- counts.alts(itemID): quanti ne hanno gli altri personaggi, o nil se non c'e'
-- una fonte; allora la colonna non esiste e non vale zero.
function Planner.ApplyInventory(materials, counts)
    counts = counts or {}
    for _, material in ipairs(materials or {}) do
        material.have = max(0, positiveInteger(counts.own and counts.own(material.itemID) or 0))
        material.alts = counts.alts and max(0, positiveInteger(counts.alts(material.itemID) or 0)) or nil
        material.missing = max(0, material.need - material.have - (material.alts or 0))
    end
    return materials
end

-- Gli oggetti da cercare all'asta: quelli che mancano e che all'asta si
-- trovano. searchable(material) dice no per i vincolati e per quelli che il
-- venditore vende a meno.
local function searchableMissing(materials, searchable)
    local out = {}
    for _, material in ipairs(materials or {}) do
        if (material.missing or 0) > 0 and (not searchable or searchable(material)) then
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
        parts[#parts + 1] = string.format("i:%d/x%d", material.itemID, material.missing)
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
            terms[#terms + 1] = { searchString = name, isExact = true, quantity = material.missing }
        end
    end
    return terms, skipped
end

-- Il costo di quello che manca: unitCost(material) e' il prezzo di un pezzo,
-- o nil. Un oggetto senza prezzo non rende il totale ignoto: si somma il resto
-- e si dice quanti mancano, come fa Market per il costo di una ricetta.
function Planner.MissingCost(materials, unitCost)
    local total, unpriced = 0, 0
    for _, material in ipairs(materials or {}) do
        if (material.missing or 0) > 0 then
            local price = unitCost(material)
            if price then
                total = total + price * material.missing
            else
                unpriced = unpriced + 1
            end
        end
    end
    return total, unpriced
end

return Planner
