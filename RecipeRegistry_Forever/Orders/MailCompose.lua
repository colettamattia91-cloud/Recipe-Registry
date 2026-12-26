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
local function linesText(lines, recipeName, wantParts)
    local parts = {}
    for _, line in ipairs(lines or {}) do
        if (line.part == true) == (wantParts == true) then
            parts[#parts + 1] = format("%dx %s", line.qty,
                recipeName(line.recipeKey) or ("recipe " .. tostring(line.recipeKey)))
        end
    end
    return concat(parts, ", ")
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
    local text = {}
    local hi = format("Hi %s,", greetingName(job.to))

    if kind == Codec.KIND_REQUEST or kind == Codec.KIND_MATERIALS then
        text[#text + 1] = hi
        text[#text + 1] = format("could you craft %s for me?", linesText(lines, recipeName))
        local reagents = linesText(lines, recipeName, true)
        if reagents ~= "" then
            text[#text + 1] = format("Please craft the reagents for it too: %s.", reagents)
        end
        if kind == Codec.KIND_MATERIALS then
            text[#text + 1] = format("In this mail (%d of %d): %s.", batch, of, itemsText(items, itemName))
        end
        -- Una richiesta parte da sola solo quando i materiali li mette tutti lui.
        if next(supplies) then
            if kind == Codec.KIND_MATERIALS then
                text[#text + 1] = format("From your side: %s.", suppliesText(supplies, itemName))
            else
                text[#text + 1] = "You provide all the materials."
            end
        end
        if order.mode == "trade" then
            text[#text + 1] = "Let's trade the result in person. Thanks!"
        else
            text[#text + 1] = format("Please send the result to %s. Thanks!", tostring(order.recipient or order.requester))
        end
    elseif kind == Codec.KIND_DELIVERY then
        text[#text + 1] = hi
        text[#text + 1] = format("here is your order: %s.", linesText(lines, recipeName))
        if of and of > 0 then
            text[#text + 1] = format("In this mail (%d of %d): %s.", batch, of, itemsText(items, itemName))
        end
    elseif kind == Codec.KIND_RETURN then
        text[#text + 1] = hi
        text[#text + 1] = format("I can't craft %s, sorry.", linesText(lines, recipeName))
        if of and of > 0 then
            text[#text + 1] = format("Returning your materials (%d of %d): %s.", batch, of, itemsText(items, itemName))
        end
    else
        return nil, "invalid-kind"
    end

    local marker, reason = Codec.Encode(spec)
    if not marker then return nil, reason end
    local body = Codec.FitBody(concat(text, "\n"), marker)
    if not body then return nil, "too-long" end
    return subjectFor(order, lines, recipeName, batch, of), body
end
