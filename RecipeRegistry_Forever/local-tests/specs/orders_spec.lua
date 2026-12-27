-- Gli ordini per posta, la parte senza gioco: il marcatore nella busta
-- (MailCodec), gli stati (OrderStates), quali pile allegare e in quante buste
-- (MailPlan), e l'archivio degli ordini con la coda (OrderStore).

local fails = 0
local function t(label, got, want)
  local ok = (got == want)
  if not ok then fails = fails + 1 end
  print(string.format("%-4s %-62s %s", ok and "ok" or "FAIL", label, tostring(got)))
end

local sent
local function freshAddon()
  sent = {}
  _G.RecipeRegistry = {
    NewModule = function()
      return {
        RegisterEvent = function() end,
        SendMessage = function(_, message, reason) sent[#sent + 1] = reason end,
      }
    end,
    Data = { GetPlayerKey = function() return "Caio Bianchi" end },
  }
  _G.RecipeRegistryOrdersDB = nil
  dofile("Orders/MailCodec.lua")
  dofile("Orders/OrderStates.lua")
  dofile("Orders/MailPlan.lua")
  dofile("Orders/OrderStore.lua")
  dofile("Orders/ShoppingPlanner.lua")
  return _G.RecipeRegistry
end

-- Un generatore prevedibile per gli id: sempre la stessa sequenza.
local function sequence(values)
  local i = 0
  return function(n)
    i = i + 1
    return ((values[i] or 1) - 1) % n + 1
  end
end

local Addon = freshAddon()
local Codec, States, Plan = Addon.OrdersMailCodec, Addon.OrderStates, Addon.OrdersMailPlan

print("== il marcatore ==")
local line = Codec.Encode({
  orderId = "k3f9", kind = "mat", lines = { { recipeKey = 13510, qty = 2 }, { recipeKey = -17635, qty = 1 } },
  batch = 1, of = 2, items = { [13423] = 20, [8846] = 60 }, crafterSupplies = { [8925] = true },
})
t("si scrive", line ~= nil, true)
t("senza barre verticali", line and line:find("|", 1, true), nil)
t("comincia con la versione", line and line:sub(1, 4), "RR1;")
t("gli oggetti in ordine di id", line and line:match("i=([^;]*)"), "8846x60,13423x20")
t("la riga intera", line, "RR1;o=k3f9;k=mat;r=13510x2,-17635x1;b=1/2;i=8846x60,13423x20;c=8925;h=" .. (line and line:match("h=(%x+)$") or "?"))

local body = "Hi Tizio, I'm asking you for 2x Flask of the Titans.\nThanks!\n" .. line
local m, why = Codec.Decode(body)
t("si rilegge da un testo con righe sopra", m and m.orderId, "k3f9")
t("tipo", m and m.kind, "mat")
t("busta 1 di 2", m and (m.batch .. "/" .. m.of), "1/2")
t("ricette: la chiave negativa resta negativa", m and m.lines[2].recipeKey, -17635)
t("oggetti", m and m.items[8846], 60)
t("reagenti dell'artigiano", m and m.crafterSupplies[8925], true)
t("con i ritorni a capo di Windows", (Codec.Decode(body:gsub("\n", "\r\n"))) ~= nil, true)
t("con spazi in fondo alla riga", (Codec.Decode(body .. "   ")) ~= nil, true)

local damaged = body:gsub("8846x60", "8846x90")
m, why = Codec.Decode(damaged)
t("un numero cambiato a mano si vede", why, "damaged")
m, why = Codec.Decode("Hi, can you make me a flask?")
t("una lettera normale non ha marcatore", why, "no-marker")
m, why = Codec.Decode("RR2;o=k3f9;k=mat;h=0000")
t("una versione futura si riconosce", why, "unknown-version")
t("un tipo sconosciuto non si scrive", (Codec.Encode({ orderId = "k3f9", kind = "zzz", lines = { { recipeKey = 1, qty = 1 } } })), nil)
t("un id con simboli non si scrive", (Codec.Encode({ orderId = "k3;9", kind = "req", lines = { { recipeKey = 1, qty = 1 } } })), nil)
t("busta oltre il totale: no", (Codec.Encode({ orderId = "k3f9", kind = "mat", lines = { { recipeKey = 1, qty = 1 } }, batch = 3, of = 2 })), nil)

local req = Codec.Encode({ orderId = "ab12", kind = "req", lines = { { recipeKey = 13444, qty = 5 } } })
m = Codec.Decode(req)
t("richiesta: busta 0 di 0", m and (m.batch .. "/" .. m.of), "0/0")
t("richiesta: nessun oggetto", m and next(m.items), nil)

local same, diff = Codec.CompareItems({ [1] = 5, [2] = 3 }, { [1] = 5, [2] = 2, [9] = 1 })
t("confronto: non coincide", same, false)
t("confronto: ne manca uno", diff[2], -1)
t("confronto: uno in piu'", diff[9], 1)
t("confronto: quello giusto non c'e'", diff[1], nil)

print("\n== il testo della busta ==")
local long = string.rep("Dreamfoil, ", 60)
local fitted = Codec.FitBody(long, line)
t("non supera 500 caratteri", #fitted <= 500, true)
t("il marcatore resta intero", fitted:sub(-#line), line)
t("e si rilegge", (Codec.Decode(fitted)) ~= nil, true)
local accented = string.rep("\195\168", 300)   -- "è" ripetuto: due byte l'uno
local cut = Codec.FitBody(accented, line)
-- il testo, poi "...", una riga vuota, l'etichetta e il marcatore
local textPart = cut:sub(1, #cut - #line - 1 - #Codec.FOOTER - 2 - 3)
t("il taglio non lascia mezzo carattere", #textPart % 2, 0)
t("una barra nel testo diventa /", Codec.FitBody("a|b", line):sub(1, 3), "a/b")
local body = Codec.FitBody("Hi Tizio,\ncould you craft it?", line)
t("fra il testo e il marcatore l'etichetta", body, "Hi Tizio,\ncould you craft it?\n\n" .. Codec.FOOTER .. "\n" .. line)
t("e si rilegge lo stesso", (Codec.Decode(body)) ~= nil, true)
local human, found = Codec.HumanText(body)
t("per le persone: solo la lettera", human, "Hi Tizio,\ncould you craft it?")
t("e dice che c'era il marcatore", found, true)
human, found = Codec.HumanText("Hi,\nsee you tonight.")
t("una lettera normale resta com'e'", human, "Hi,\nsee you tonight.")
t("senza marcatore", found, false)
t("una busta di prima, senza etichetta: via il marcatore", (Codec.HumanText("Hi\n" .. line)), "Hi")
t("oggetto: 64 caratteri", #Codec.FitSubject(string.rep("x", 100)), 64)
t("oggetto corto: com'e'", Codec.FitSubject("Craft order ab12"), "Craft order ab12")

print("\n== gli id ==")
local id = Codec.NewId({}, sequence({ 1, 2, 3, 4, 5, 6 }))
t("sei caratteri maiuscoli", id, "ABCDEF")
id = Codec.NewId({ ABCDEF = true }, sequence({ 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12 }))
t("se e' preso ne sceglie un altro", id, "GHJKMN")
t("l'alfabeto non ha I, L, O, 0, 1", Codec.ID_ALPHABET:find("[ILO01]"), nil)
t("ne' minuscole", Codec.ID_ALPHABET:find("%l"), nil)
t("un id di prima vale ancora", Codec.IsValidId("efgh"), true)
t("per le persone con il cancelletto", Codec.DisplayId("K7Q2MD"), "#K7Q2MD")

print("\n== gli stati ==")
t("out: dalla coda a spedito", States.CanMove("out", "queued", "sent"), true)
t("out: da spedito ad annullato no", (States.CanMove("out", "sent", "cancelled")), false)
t("out: rifiutato prima che parta tutto", States.CanMove("out", "queued", "returned"), true)
t("in: da ricevuto a rifiutato", States.CanMove("in", "received", "refused"), true)
t("in: da spedito a lavorazione no", (States.CanMove("in", "shipped", "crafting")), false)
t("chiuso e' finale", States.IsFinal("out", "closed"), true)
t("annullato non e' aperto", States.IsOpen("out", "cancelled"), false)
t("etichetta", States.Label("out", "queued"), "Waiting to be sent")
t("stato sconosciuto", (States.CanMove("out", "boh", "sent")), false)

print("\n== quali pile allegare ==")
local function slot(bag, s, itemID, count) return { bag = bag, slot = s, itemID = itemID, count = count } end
local bags = {
  slot(0, 1, 13464, 20), slot(0, 2, 13464, 20), slot(0, 3, 13464, 15), slot(0, 4, 13464, 5),
  slot(1, 1, 8925, 20), slot(1, 2, 13465, 7),
}
local att, missing = Plan.Attachments(bags, { [13464] = 25 })
t("25 su 20+20+15+5: due allegati", #att, 2)
t("prima la pila piu' grande, intera", att[1].count, 20)
t("poi quella esatta, senza dividere", att[2].count .. (att[2].split and " divisa" or ""), "5")
att = Plan.Attachments(bags, { [13464] = 15 })
t("15: la pila esatta", att[1].slot .. "/" .. att[1].count, "3/15")
att = Plan.Attachments(bags, { [8925] = 12 })
t("12 su 20: si divide", att[1].split, true)
t("e si allegano 12", att[1].count, 12)
att, missing = Plan.Attachments(bags, { [13465] = 10 })
t("ne mancano 3", missing[13465], 3)
t("i 7 che ci sono si allegano lo stesso nel conto", att[1].count, 7)

local many = {}
for i = 1, 30 do many[#many + 1] = slot(2, i, 4306, 1) end
local envelopes = Plan.Envelopes((Plan.Attachments(many, { [4306] = 30 })))
t("30 pile singole: tre buste", #envelopes, 3)
t("la prima ne ha 12", #envelopes[1].attachments, 12)
t("l'ultima 6", envelopes[3].items[4306], 6)
local ok, reason = Plan.ForEnvelope(many, { [4306] = 13 }, 5)
t("13 pile in una busta: troppe", reason, "too-many-stacks")
ok, reason = Plan.ForEnvelope(bags, { [8925] = 12 }, 0)
t("dividere senza spazio libero: no", reason, "no-free-slot")
ok, reason = Plan.ForEnvelope(bags, { [8925] = 12 }, 1)
t("con uno spazio libero si'", ok and #ok, 1)
local env, why2, what = Plan.ForOrder(bags, { [13464] = 60, [13465] = 9 }, 2)
t("ordine: cosa manca", why2 .. " " .. tostring(what and what[13465]), "missing 2")
env = Plan.ForOrder(bags, { [13464] = 60, [8925] = 20, [13465] = 7 }, 2)
t("ordine: una busta sola", env and #env, 1)

print("\n== l'archivio: un ordine con i materiali ==")
Addon = freshAddon()
local Store = Addon.OrderStore
Store:OnInitialize()
local order, err = Store:CreateOutgoing({
  crafter = "Tizio Rossi",
  lines = { { recipeKey = 13510, qty = 2 } },
  materials = { [8846] = 60, [13423] = 20, [8925] = 2 },
  crafterSupplies = { [8925] = true },
}, sequence({ 5, 6, 7, 8, 9, 10 }))
t("creato", order and order.key, "out:EFGHJK")
t("in coda", order and order.status, "queued")
t("il committente sono io", order and order.requester, "Caio Bianchi")
t("i reagenti dell'artigiano non si spediscono", order and order.materials[8925], nil)
local jobs = Store:PendingJobs()
t("un lavoro solo: richiesta e materiali insieme", #jobs, 1)
t("ed e' di materiali", jobs[1].kind, "mat")
t("all'artigiano", jobs[1].to, "Tizio Rossi")
t("avvisa la UI", sent[#sent], "create")

Store:SetEnvelopes(jobs[1], { { items = { [8846] = 60 } }, { items = { [13423] = 20 } } })
local index = Store:NextEnvelope(jobs[1])
t("prima busta", index, 1)
t("si puo' annullare finche' non parte niente", (Store:CanCancel(order)), true)
Store:MarkSent(jobs[1], 1)
t("dopo la prima: ancora in coda", order.status, "queued")
t("e non si annulla piu'", select(2, Store:CanCancel(order)), "items-sent")
t("prossima busta", (Store:NextEnvelope(jobs[1])), 2)
Store:MarkSent(jobs[1], 2)
t("tutto partito", order.status, "sent")
Store:AdvanceAfterSending(order)
t("niente piu' in coda", #Store:PendingJobs(), 0)
t("la storia lo dice", order.history[#order.history].what, "Everything sent to Tizio Rossi")

print("\n== senza materiali, annullare, i limiti ==")
local bare = Store:CreateOutgoing({ crafter = "Sempronio", lines = { { recipeKey = 10, qty = 1 } } }, sequence({ 13, 14, 15, 16, 17, 18 }))
jobs = Store:JobsFor(bare.key)
t("nessun materiale: una richiesta", jobs[1].kind, "req")
t("una sola", #jobs, 1)
local returned = {}
Addon.ShoppingList = { ReturnOrder = function(_, o) returned[#returned + 1] = o end }
t("annullato", Store:Cancel(bare.key), true)
t("stato", bare.status, "cancelled")
t("le sue righe tornano in lista", returned[1] and returned[1].key, bare.key)
Addon.ShoppingList = nil
t("il suo lavoro esce dalla coda", #Store:JobsFor(bare.key), 0)
t("a me stesso no", select(2, Store:CreateOutgoing({ crafter = "Caio Bianchi", lines = { { recipeKey = 1, qty = 1 } } })), "self")
t("senza ricette no", select(2, Store:CreateOutgoing({ crafter = "Tizio Rossi", lines = {} })), "no-lines")
local nine = {}
for i = 1, 9 do nine[i] = { recipeKey = i, qty = 1 } end
t("nove ricette: troppe per una busta", select(2, Store:CreateOutgoing({ crafter = "Tizio Rossi", lines = nine })), "too-many-lines")

print("\n== la memoria si rilegge e si ripulisce ==")
local db = _G.RecipeRegistryOrdersDB
db.orders["out:zzzz"] = { id = "zz;z", side = "out", status = "queued", lines = { { recipeKey = 1, qty = 1 } } }
db.orders["out:yyyy"] = { id = "yyyy", side = "out", status = "boh", lines = { { recipeKey = 1, qty = 1 } } }
db.outbox[#db.outbox + 1] = { orderKey = "out:nessuno", kind = "mat", to = "X", items = {} }
Store:Load()
t("un id rovinato se ne va", Store:GetOrder("out:zzzz"), nil)
t("uno stato sconosciuto se ne va", Store:GetOrder("out:yyyy"), nil)
t("un lavoro senza ordine se ne va", #Store:JobsFor("out:nessuno"), 0)
t("gli ordini buoni restano", Store:GetOrder(order.key) ~= nil, true)
t("la lista della spesa non si tocca", db.list, nil)
Store:Close(order.key)
Store:PruneOutbox()
t("chiuso: i suoi lavori partiti escono dalla coda", #Store:JobsFor(order.key), 0)
t("aperti in uscita: nessuno", #Store:List("out", true), 0)
t("tutti in uscita: il chiuso e l'annullato", #Store:List("out"), 2)

print("\n== la storia: cinquanta chiusi al massimo ==")
t("la storia: il chiuso e l'annullato", #Store:History(), 2)
t("chiuso da spedito", order.closedFrom, "sent")
t("annullato dalla coda", bare.closedFrom, "queued")
for i = 1, 52 do
  db.orders["out:old" .. i] = { id = "old" .. i, side = "out", status = "closed", closedAt = i,
    lines = { { recipeKey = 1, qty = 1 } }, history = {} }
end
db.orders["out:wait"] = { id = "wait", side = "out", status = "closed", closedAt = 0,
  lines = { { recipeKey = 1, qty = 1 } }, history = {} }
db.outbox[#db.outbox + 1] = { orderKey = "out:wait", kind = "req", to = "Tizio Rossi", items = {} }
db.orders["out:open"] = { id = "open", side = "out", status = "queued", updatedAt = 0,
  lines = { { recipeKey = 1, qty = 1 } }, history = {} }
Store:Load()
t("se ne vanno i quattro piu' vecchi", Store:GetOrder("out:old4"), nil)
t("il quinto resta", Store:GetOrder("out:old5") ~= nil, true)
t("uno con una busta in coda resta", Store:GetOrder("out:wait") ~= nil, true)
t("un aperto non si tocca", Store:GetOrder("out:open") ~= nil, true)
t("i chiusi di adesso restano", Store:GetOrder(order.key) ~= nil, true)
t("cinquanta, piu' quello in coda", #Store:History(), Store.MAX_CLOSED + 1)
t("i piu' recenti per primi", Store:History()[3].key, "out:old52")
Store:SetStatus(Store:GetOrder("out:open"), "cancelled", "Cancelled")
t("chiuderne uno ne toglie un altro", Store:GetOrder("out:old5"), nil)
t("e la storia resta a cinquanta", #Store:History(), Store.MAX_CLOSED + 1)
db.orders["out:open"], db.orders["out:wait"] = nil, nil
for i = 1, 52 do db.orders["out:old" .. i] = nil end
t("chi ordina non lascia tracce", next(db.gone), nil)

print("\n== un ricevuto tolto dalla storia non torna dalla sua busta ==")
local stamp = os.time()
for i = 1, 51 do
  db.orders["in:Tizio Rossi:ri" .. i] = { id = "ri" .. i, side = "in", status = "closed", closedAt = stamp + i,
    createdAt = stamp - 100 + i, requester = "Tizio Rossi", lines = { { recipeKey = 1, qty = 1 } }, history = {} }
end
Store:Load()
t("il piu' vecchio se ne va", Store:GetOrder("in:Tizio Rossi:ri1"), nil)
t("e lascia la sua chiave, con l'ora d'arrivo", db.gone["in:Tizio Rossi:ri1"], stamp - 99)
local stale = Codec.Decode(Codec.Encode({ orderId = "ri1", kind = "mat", lines = { { recipeKey = 1, qty = 1 } },
  batch = 1, of = 1, items = { [2589] = 2 } }))
t("la sua busta svuotata non fa un ordine nuovo",
  Store:RecordMail({ sender = "Tizio Rossi", marker = stale, attachments = {} }), nil)
t("niente ordine", Store:GetOrder("in:Tizio Rossi:ri1"), nil)
local other = Codec.Decode(Codec.Encode({ orderId = "ri1", kind = "mat", lines = { { recipeKey = 1, qty = 1 } },
  batch = 1, of = 1, items = { [2589] = 2 } }))
t("lo stesso id da un altro committente si'",
  (Store:RecordMail({ sender = "Sempronio Verdi", marker = other, attachments = { [2589] = 2 } }) or {}).what, "new-order")
db.gone["in:Tizio Rossi:vecchio"] = stamp - Store.GONE_SECONDS - 1
db.gone["in:Tizio Rossi:fresco"] = stamp - 10
db.gone[7] = stamp
Store:Load()
t("passati 31 giorni la chiave se ne va", db.gone["in:Tizio Rossi:vecchio"], nil)
t("prima resta", db.gone["in:Tizio Rossi:fresco"], stamp - 10)
t("una chiave rovinata se ne va", db.gone[7], nil)
for i = 1, 51 do db.orders["in:Tizio Rossi:ri" .. i] = nil end
db.orders["in:Sempronio Verdi:ri1"] = nil
db.gone = {}

print("\n== consegnato, spedito, rimandato: si chiudono da soli ==")
db.orders["out:dlv1"] = { id = "dlv1", side = "out", status = "delivered", updatedAt = 77,
  lines = { { recipeKey = 1, qty = 1 } }, history = {} }
db.orders["in:Tizio Rossi:shp1"] = { id = "shp1", side = "in", status = "shipped", updatedAt = 78,
  requester = "Tizio Rossi", lines = { { recipeKey = 1, qty = 1 } }, history = {} }
db.orders["out:snt1"] = { id = "snt1", side = "out", status = "sent", updatedAt = 79,
  lines = { { recipeKey = 1, qty = 1 } }, history = {} }
Store:Load()
local loaded = Store:GetOrder("out:dlv1")
t("salvato su Delivered: chiuso al caricamento", loaded and loaded.status, "closed")
t("e ricorda com'e' finito", loaded and loaded.closedFrom, "delivered")
t("chiuso quando e' arrivato", loaded and loaded.closedAt, 77)
t("anche lo Shipped dell'artigiano", Store:GetOrder("in:Tizio Rossi:shp1").status, "closed")
local waiting = Store:GetOrder("out:snt1")
t("un Sent aspetta ancora", waiting.status, "sent")
Store:SetStatus(waiting, "delivered", "Delivered")
t("consegnato: chiuso subito", waiting.status, "closed")
t("da Delivered", waiting.closedFrom, "delivered")
t("la storia dice Delivered", waiting.history[#waiting.history].what, "Delivered")
db.orders["out:dlv1"], db.orders["in:Tizio Rossi:shp1"], db.orders["out:snt1"] = nil, nil, nil

print("\n== dalla lista agli ordini ==")
Addon = freshAddon()
Store = Addon.OrderStore
Store:OnInitialize()
-- Una lista finta: le righe pronte come le da' ShoppingList:ReadyOrderRows, e
-- quelle che diventano ordini escono.
local function fakeList(rows)
  local list = { rows = rows, taken = {} }
  function list:ReadyOrderRows() return self.rows end
  function list:TakeRows(entries)
    for _, entry in ipairs(entries) do self.taken[#self.taken + 1] = entry end
  end
  return list
end
local function row(crafter, recipeKey, qty, send, extra)
  local r = { entry = { recipeKey = recipeKey, crafter = crafter }, crafter = crafter, recipeKey = recipeKey,
    qty = qty, send = send or {}, supplies = {}, mode = "mail" }
  for k, v in pairs(extra or {}) do r[k] = v end
  return r
end
Addon.ShoppingList = fakeList({
  row("Tizio Rossi", 13510, 2, { [8846] = 60 }),
  row("Sempronio", 13444, 5, { [13463] = 15 }),
  row("Tizio Rossi", 13444, 1, { [13463] = 3 }),
  row("Tizio Rossi", 13510, 1, { [8846] = 30 }),
})
local created, failed = Store:QueueFromList()
t("due artigiani, due ordini", #created, 2)
t("niente fallito", #failed, 0)
t("il primo e' di Tizio", created[1] and created[1].crafter, "Tizio Rossi")
t("con due ricette", created[1] and #created[1].lines, 2)
t("le righe della stessa ricetta si sommano", created[1] and created[1].lines[1].qty, 3)
t("e i materiali anche", created[1] and created[1].materials[8846], 90)
t("il secondo e' di Sempronio", created[2] and created[2].crafter, "Sempronio")
t("le righe ordinate escono dalla lista", #Addon.ShoppingList.taken, 4)
t("in coda due lavori", #Store:PendingJobs(), 2)

Addon.ShoppingList = fakeList({ row("Tizio Rossi", 1, 1, {}, { recipient = "Tizia Verdi" }), row("Tizio Rossi", 2, 1) })
created = Store:QueueFromList()
t("un'altra consegna: un altro ordine", #created, 2)
t("che lo ricorda", created[1] and created[1].recipient, "Tizia Verdi")

local many = {}
for i = 1, 10 do many[i] = row("Sempronio", 100 + i, 1) end
Addon.ShoppingList = fakeList(many)
created = Store:QueueFromList()
t("dieci ricette allo stesso artigiano: due ordini", #created, 2)
t("il primo pieno", created[1] and #created[1].lines, Store.MAX_LINES)

Addon.ShoppingList = fakeList({ row("Caio Bianchi", 7, 1) })
created, failed = Store:QueueFromList()
t("una riga che non puo' partire resta in lista", #Addon.ShoppingList.taken, 0)
t("e lo dice", failed[1] and failed[1].reason, "self")

Addon.ShoppingList = nil
created = Store:QueueFromList()
t("senza lista: niente, senza errori", #created, 0)

print("\n== le righe dei reagenti che fa l'artigiano ==")
local withParts = Codec.Encode({ orderId = "pp01", kind = "req",
  lines = { { recipeKey = 14048, qty = 24, part = true }, { recipeKey = 14048, qty = 10 }, { recipeKey = 13858, qty = 3 } } })
t("si scrivono per posizione", withParts and withParts:match("p=([^;]*)"), "1")
local partsBack = Codec.Decode(withParts or "")
t("si rileggono", partsBack and partsBack.lines[1].part, true)
t("la stessa ricetta ordinata per se' resta senza segno", partsBack and partsBack.lines[2].part, nil)
t("e la terza pure", partsBack and partsBack.lines[3].part, nil)
local noParts = Codec.Encode({ orderId = "pp02", kind = "req", lines = { { recipeKey = 13858, qty = 3 } } })
t("senza reagenti, niente campo", noParts and noParts:find("p=", 1, true), nil)

print(fails == 0 and "\nTUTTO OK" or ("\nFALLITI: " .. fails))
os.exit(fails == 0 and 0 or 1)
