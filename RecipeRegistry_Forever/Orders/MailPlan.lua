local Addon = _G.RecipeRegistry

-- Quali pile delle borse allegare, e in quante buste.
--
-- Le buste non si decidono quando si crea l'ordine ma alla cassetta, dalle pile
-- che ci sono davvero: 60 Dreamfoil in tre pile da 20 sono tre allegati, in
-- 20 + 20 + 15 + 5 sono quattro. E' quello che fa TSM su Forever quando spedisce
-- (LibTSMService/Source/Mail/Internal/Send.lua), con la stessa precedenza:
--
--   1. una pila con la quantita' esatta che manca;
--   2. altrimenti la pila piu' grande, intera, se non basta da sola;
--   3. altrimenti si divide la pila che avanza: la parte da spedire va in uno
--      spazio libero della borsa e si allega da li'.
--
-- Una pila divisa occupa uno spazio libero finche' la busta non parte, quindi una
-- busta non puo' chiedere piu' divisioni degli spazi liberi.
--
-- Tutto qui e' puro: le borse arrivano come elenco, chi le legge e' altrove.
local Plan = {}
Addon.OrdersMailPlan = Plan

Plan.MAX_ATTACHMENTS = 12

local sort = table.sort

-- slots: le pile utilizzabili, { bag, slot, itemID, count }. Chi le passa ha
--        gia' tolto quelle vincolate e quelle bloccate.
-- want:  id -> quantita' da spedire.
--
-- Restituisce gli allegati, { itemID, count, bag, slot, split }, nell'ordine
-- degli id, e quello che manca (id -> quantita'), vuoto se c'e' tutto.
function Plan.Attachments(slots, want)
    local byItem = {}
    for _, slot in ipairs(slots or {}) do
        local id, count = slot.itemID, tonumber(slot.count) or 0
        if want and want[id] and count > 0 then
            byItem[id] = byItem[id] or {}
            byItem[id][#byItem[id] + 1] = slot
        end
    end

    local ids = {}
    for id, count in pairs(want or {}) do
        if (tonumber(count) or 0) > 0 then ids[#ids + 1] = id end
    end
    sort(ids)

    local attachments, missing = {}, {}
    for _, id in ipairs(ids) do
        local need = want[id]
        local pool = {}
        for i, slot in ipairs(byItem[id] or {}) do pool[i] = slot end
        -- La piu' grande per prima; a parita', l'ordine delle borse.
        sort(pool, function(a, b)
            if a.count ~= b.count then return a.count > b.count end
            if a.bag ~= b.bag then return a.bag < b.bag end
            return a.slot < b.slot
        end)
        while need > 0 and #pool > 0 do
            local exact
            for i, slot in ipairs(pool) do
                if slot.count == need then exact = i; break end
            end
            local index = exact or 1
            local slot = table.remove(pool, index)
            if slot.count <= need then
                attachments[#attachments + 1] = { itemID = id, count = slot.count, bag = slot.bag, slot = slot.slot }
                need = need - slot.count
            else
                attachments[#attachments + 1] = { itemID = id, count = need, bag = slot.bag, slot = slot.slot, split = true }
                need = 0
            end
        end
        if need > 0 then missing[id] = need end
    end
    return attachments, missing
end

-- Gli allegati in buste da MAX_ATTACHMENTS. Ogni busta: { attachments, items
-- (id -> quantita'), splits }.
function Plan.Envelopes(attachments, maxPerEnvelope)
    maxPerEnvelope = maxPerEnvelope or Plan.MAX_ATTACHMENTS
    local envelopes, current = {}, nil
    for _, attachment in ipairs(attachments or {}) do
        if not current or #current.attachments >= maxPerEnvelope then
            current = { attachments = {}, items = {}, splits = 0 }
            envelopes[#envelopes + 1] = current
        end
        current.attachments[#current.attachments + 1] = attachment
        current.items[attachment.itemID] = (current.items[attachment.itemID] or 0) + attachment.count
        if attachment.split then current.splits = current.splits + 1 end
    end
    return envelopes
end

-- La busta si puo' preparare con queste borse? Restituisce gli allegati, o nil e
-- il motivo: missing (con cosa manca), too-many-stacks (le pile sono troppo
-- sparpagliate per 12 allegati), no-free-slot (servono divisioni e non c'e'
-- spazio).
function Plan.ForEnvelope(slots, items, freeSlots)
    local attachments, missing = Plan.Attachments(slots, items)
    if next(missing) then return nil, "missing", missing end
    if #attachments > Plan.MAX_ATTACHMENTS then return nil, "too-many-stacks" end
    local splits = 0
    for _, attachment in ipairs(attachments) do
        if attachment.split then splits = splits + 1 end
    end
    if splits > (tonumber(freeSlots) or 0) then return nil, "no-free-slot" end
    return attachments
end

-- Quello che si sa spedire tutto insieme: le buste e quante sono. nil e il
-- motivo come ForEnvelope, controllato busta per busta.
function Plan.ForOrder(slots, items, freeSlots)
    local attachments, missing = Plan.Attachments(slots, items)
    if next(missing) then return nil, "missing", missing end
    local envelopes = Plan.Envelopes(attachments)
    for _, envelope in ipairs(envelopes) do
        if envelope.splits > (tonumber(freeSlots) or 0) then return nil, "no-free-slot" end
    end
    return envelopes
end
