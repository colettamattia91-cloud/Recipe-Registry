local Addon = _G.RecipeRegistry

-- Gli stati di un ordine, sui due lati, e i passaggi permessi.
--
-- Ogni lato tiene la sua copia dell'ordine e la fa avanzare da quello che vede:
-- le sue azioni (spedire, annullare, rifiutare) e le buste che trova in cassetta.
-- Non c'e' un terzo che mette d'accordo le due copie, quindi qui non ci sono
-- attori: un passaggio o e' permesso o no.
--
-- L'id e' fisso e resta nel database; la frase che si legge sta a parte, cosi'
-- si puo' riscrivere senza toccare gli ordini salvati.
--
-- Committente (side "out"):
--
--   queued ─► sent ─► delivered ─► closed
--     │         ├──► returned ──► closed
--     │         └──► closed            (ricevuto a mano, per esempio con lo scambio)
--     ├──► cancelled                   (solo finche' niente con oggetti e' partito)
--     └──► returned                    (l'artigiano rifiuta prima che parta tutto)
--
-- Un ordine chiesto con Ask (OrderAsk) comincia prima, e i materiali passano di
-- mano o per posta:
--
--   asked ─► accepted ─► sent (dati a mano) | queued (per posta) ─► come sopra
--     └──────────┴─────► declined ─► closed
--                └─────► returned        (dati in parte, e l'artigiano li rimanda)
--
-- Artigiano (side "in"):
--
--   received ─► materials ─► crafting ─► shipped ─► closed
--       │           │            │
--       └───────────┴────────────┴─► refused ─► returned ─► closed
--
-- Un ordine chiesto con Ask comincia da asked, e aspetta una risposta:
--
--   asked ─► received (accettato) ─► come sopra
--     ├────► declined ─► closed
--     └────► withdrawn ─► closed       (chi ha chiesto ci ha ripensato)
--
-- delivered, shipped, returned, declined e withdrawn non si fermano: dicono com'e' finito, e
-- l'ordine passa subito a closed (OrderStore, closeEnded).
--
-- Da received, materials e crafting si chiude anche a mano: un ordine fatto e
-- consegnato con uno scambio non passa dalla posta. Da received si spedisce
-- anche senza passare da crafting: quello che si consegna puo' essere stato
-- fatto prima, o con un craft che l'addon non ha visto.
local States = {}
Addon.OrderStates = States

local OUT, IN = "out", "in"
States.OUT, States.IN = OUT, IN

local DEFINITIONS = {
    out = {
        asked     = { label = "Requested, waiting for an answer",
            next = { "accepted", "declined", "queued", "sent", "delivered", "cancelled" } },
        accepted  = { label = "Accepted", next = { "declined", "queued", "sent", "delivered", "returned", "cancelled" } },
        declined  = { label = "Declined", next = { "closed" } },
        queued    = { label = "Waiting to be sent", next = { "sent", "cancelled", "returned" } },
        sent      = { label = "Sent, waiting for the crafter", next = { "delivered", "returned", "closed" } },
        delivered = { label = "Delivered", next = { "closed" } },
        returned  = { label = "Returned", next = { "closed" } },
        closed    = { label = "Closed", final = true },
        cancelled = { label = "Cancelled", final = true },
    },
    ["in"] = {
        asked     = { label = "Waiting for your answer", next = { "received", "declined", "withdrawn" } },
        declined  = { label = "Declined", next = { "closed" } },
        withdrawn = { label = "Withdrawn", next = { "closed" } },
        received  = { label = "Request received",
            next = { "materials", "crafting", "shipped", "refused", "declined", "withdrawn", "closed" } },
        materials = { label = "Materials arrived", next = { "crafting", "shipped", "refused", "closed" } },
        crafting  = { label = "In progress", next = { "shipped", "refused", "closed" } },
        shipped   = { label = "Shipped", next = { "closed" } },
        refused   = { label = "Refused", next = { "returned", "closed" } },
        returned  = { label = "Returned", next = { "closed" } },
        closed    = { label = "Closed", final = true },
    },
}

States.INITIAL = { out = "queued", ["in"] = "received" }

local function definition(side, status)
    local states = DEFINITIONS[side]
    return states and states[status] or nil
end

function States.IsValid(side, status)
    return definition(side, status) ~= nil
end

function States.IsFinal(side, status)
    local def = definition(side, status)
    return def ~= nil and def.final == true
end

-- Aperto: ancora da seguire. Un ordine chiuso o annullato resta nella storia.
function States.IsOpen(side, status)
    local def = definition(side, status)
    return def ~= nil and not def.final
end

function States.Label(side, status)
    local def = definition(side, status)
    return def and def.label or tostring(status)
end

-- Restituisce se il passaggio e' permesso, e altrimenti perche' no.
function States.CanMove(side, from, to)
    local def = definition(side, from)
    if not def then return false, "unknown-state" end
    if not definition(side, to) then return false, "unknown-target" end
    if from == to then return true end
    for _, allowed in ipairs(def.next or {}) do
        if allowed == to then return true end
    end
    return false, "not-allowed"
end

function States.Next(side, status)
    local def = definition(side, status)
    local out = {}
    for i, value in ipairs(def and def.next or {}) do out[i] = value end
    return out
end
