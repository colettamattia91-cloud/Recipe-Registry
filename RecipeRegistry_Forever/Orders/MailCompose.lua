local Addon = _G.RecipeRegistry

-- Oggetto e testo delle buste d'ordine: quello che leggono le persone, con il
-- marcatore in fondo.
--
-- Il testo e' in inglese come il resto dell'addon, e dice tutto quello che
-- serve a chi non ha l'addon: cosa si chiede, cosa c'e' nella busta, cosa deve
-- mettere l'artigiano, a chi rimandare. Chi ha l'addon legge il marcatore.
--
-- I nomi arrivano da due funzioni (ricetta, oggetto), cosi' qui non si chiama
-- il gioco e la spec prova i testi da sola.
local Compose = {}
Addon.OrdersMailCompose = Compose

local Codec = Addon.OrdersMailCodec
local format, concat, sort = string.format, table.concat, table.sort

local function greetingName(memberKey)
    if type(memberKey) ~= "string" or memberKey == "" then return "there" end
    return memberKey:match("^(%S+)") or memberKey
end

-- Le righe "part" sono i reagenti che l'artigiano fa per le altre righe: non
-- sono cio' che si ordina ne' cio' che si consegna, quindi il testo le dice a
-- parte (wantParts) e le altre volte le salta.
-- limit: quante ricette nominare; le altre diventano "and N more".
local function linesText(lines, recipeName, wantParts, limit)
    local parts, total = {}, 0
    for _, line in ipairs(lines or {}) do
        if (line.part == true) == (wantParts == true) then
            total = total + 1
            if not limit or #parts < limit then
                parts[#parts + 1] = format("%dx %s", line.qty,
                    recipeName(line.recipeKey) or ("recipe " .. tostring(line.recipeKey)))
            end
        end
    end
    local text = concat(parts, ", ")
    if total > #parts then text = format("%s and %d more", text, total - #parts) end
    return text
end

-- Una consegna in parte: "3 of 5 Mooncloth Robe" per ogni riga ordinata.
local function doneText(lines, done, recipeName, limit)
    local parts, total = {}, 0
    for index, line in ipairs(lines or {}) do
        if not line.part then
            total = total + 1
            if not limit or #parts < limit then
                parts[#parts + 1] = format("%d of %d %s", tonumber(done[index]) or 0, line.qty,
                    recipeName(line.recipeKey) or ("recipe " .. tostring(line.recipeKey)))
            end
        end
    end
    local text = concat(parts, ", ")
    if total > #parts then text = format("%s and %d more", text, total - #parts) end
    return text
end

local function orderedLines(lines)
    local n = 0
    for _, line in ipairs(lines or {}) do
        if not line.part then n = n + 1 end
    end
    return n
end

local function sortedIds(map)
    local ids = {}
    for id in pairs(map or {}) do ids[#ids + 1] = id end
    sort(ids)
    return ids
end

local function itemsText(items, itemName)
    local parts = {}
    for _, id in ipairs(sortedIds(items)) do
        parts[#parts + 1] = format("%d %s", items[id], itemName(id) or ("item " .. id))
    end
    return concat(parts, ", ")
end

local function suppliesText(supplies, itemName)
    local parts = {}
    for _, id in ipairs(sortedIds(supplies)) do
        parts[#parts + 1] = itemName(id) or ("item " .. id)
    end
    return concat(parts, ", ")
end

local function subjectFor(order, lines, recipeName, batch, of)
    local what
    if orderedLines(lines) == 1 then
        what = linesText(lines, recipeName)
    else
        what = format("%d recipes", orderedLines(lines))
    end
    local part = (of and of > 1) and format(" (%d/%d)", batch, of) or ""
    return Codec.FitSubject(format("Craft order %s%s: %s", Codec.DisplayId(order.id), part, what))
end

-- order: l'ordine; job: il lavoro in coda (kind, items); batch e of per una
-- busta con oggetti, items quelli di questa busta. names: { recipe = fn(key),
-- item = fn(id) }. Restituisce oggetto e testo, o nil e il motivo.
function Compose.Build(order, job, batch, of, items, names)
    names = names or {}
    local recipeName = names.recipe or function() return nil end
    local itemName = names.item or function() return nil end
    local lines = order.lines or {}
    local supplies = order.crafterSupplies or {}
    local kind = job.kind

    local spec = {
        orderId = order.id, kind = kind, lines = lines,
        batch = batch or 0, of = of or 0, items = items or {},
        crafterSupplies = supplies,
    }
    if kind == Codec.KIND_REQUEST or kind == Codec.KIND_MATERIALS then
        spec.recipient = order.recipient
        spec.mode = order.mode
    end
    -- Una consegna in parte (Crafting:PartialDelivery): i pezzi fatti e i
    -- materiali che non sono serviti.
    local done = kind == Codec.KIND_DELIVERY and type(job.done) == "table" and job.done or nil
    spec.done = done
    if kind ~= Codec.KIND_REQUEST and kind ~= Codec.KIND_MATERIALS
        and kind ~= Codec.KIND_DELIVERY and kind ~= Codec.KIND_RETURN then
        return nil, "invalid-kind"
    end
    -- Prima il marcatore: il testo deve starci accanto, nei 500 caratteri.
    local marker, reason = Codec.Encode(spec)
    if not marker then return nil, reason end
    local room = Codec.TextRoom(marker)
    local hi = format("Hi %s,", greetingName(job.to))

    -- Le righe vanno in ordine d'importanza, perche' quando il testo non ci sta
    -- FitBody taglia la coda. Fino al 27/12 l'ultima riga era a chi mandare il
    -- risultato: un ordine di quattro ricette con otto materiali la perdeva gia'
    -- ("Pl..."). A chi ha l'addon non manca niente, legge il marcatore; ma la
    -- busta la legge anche chi non ce l'ha, o ha una versione senza ordini.
    -- short: i materiali senza l'elenco, che la busta mostra gia' negli allegati;
    -- limit: quante ricette nominare.
    local function write(short, limit)
        local text = { hi }
        if kind == Codec.KIND_REQUEST or kind == Codec.KIND_MATERIALS then
            text[#text + 1] = format("could you craft %s for me?", linesText(lines, recipeName, false, limit))
            local reagents = linesText(lines, recipeName, true, limit)
            if reagents ~= "" then
                text[#text + 1] = format("Please craft the reagents for it too: %s.", reagents)
            end
            if order.mode == "trade" then
                text[#text + 1] = "Let's trade the result in person."
            else
                text[#text + 1] = format("Please send the result to %s.", tostring(order.recipient or order.requester))
            end
            -- Una richiesta parte da sola solo quando i materiali li mette tutti lui.
            if next(supplies) then
                if kind == Codec.KIND_MATERIALS then
                    text[#text + 1] = format("From your side: %s.", suppliesText(supplies, itemName))
                else
                    text[#text + 1] = "You provide all the materials."
                end
            end
            if kind == Codec.KIND_MATERIALS then
                if not short then
                    text[#text + 1] = format("In this mail (%d of %d): %s.", batch, of, itemsText(items, itemName))
                elseif of > 1 then
                    text[#text + 1] = format("This mail has part of the materials (%d of %d).", batch, of)
                else
                    text[#text + 1] = "All the materials are in this mail."
                end
            end
            text[#text + 1] = "Thanks!"
        elseif kind == Codec.KIND_DELIVERY then
            if done then
                text[#text + 1] = format("here is what I could craft of your order: %s.",
                    doneText(lines, done, recipeName, limit))
                text[#text + 1] = "I can't finish it, so the materials I didn't use come back with it."
            else
                text[#text + 1] = format("here is your order: %s.", linesText(lines, recipeName, false, limit))
            end
            if of and of > 0 then
                if not short then
                    text[#text + 1] = format("In this mail (%d of %d): %s.", batch, of, itemsText(items, itemName))
                elseif of > 1 then
                    text[#text + 1] = format("This is mail %d of %d.", batch, of)
                end
            end
        else
            text[#text + 1] = format("I can't craft %s, sorry.", linesText(lines, recipeName, false, limit))
            if of and of > 0 then
                if not short then
                    text[#text + 1] = format("Returning your materials (%d of %d): %s.", batch, of, itemsText(items, itemName))
                else
                    text[#text + 1] = format("Returning your materials (%d of %d).", batch, of)
                end
            end
        end
        return concat(text, "\n")
    end

    -- Per gradi: tutto; i materiali senza elenco; una ricetta nominata in meno
    -- alla volta. Se non basta nemmeno una, taglia FitBody.
    local text = write(false)
    if #text > room then text = write(true) end
    local limit = #lines
    while #text > room and limit > 1 do
        limit = limit - 1
        text = write(true, limit)
    end
    local body = Codec.FitBody(text, marker)
    if not body then return nil, "too-long" end
    return subjectFor(order, lines, recipeName, batch, of), body
end
