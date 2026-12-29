-- Ask: gli ordini dei craft che non producono un oggetto, chiesti con un
-- sussurro dell'addon (Orders/OrderAsk.lua).
--
-- Due giocatori, ognuno con il suo addon e il suo archivio, e in mezzo un filo
-- finto che consegna quando lo si dice e puo' perdere i messaggi: sul server di
-- Forever succede davvero.

local fails = 0
local function t(label, got, want)
  local ok = (got == want)
  if not ok then fails = fails + 1 end
  print(string.format("%-4s %-66s %s", ok and "ok" or "FAIL", label, tostring(got)))
end

local clock = 1000000
_G.time = function() return clock end

local CRUSADER, FIERY, AGILITY, SHIELD, FLASK = -20034, -13898, -23800, -13905, 13510
local SHARD, ORB, WATER, POTION, BOUND = 14344, 12811, 7080, 13444, 99001
local RECIPES = {
  [CRUSADER] = { label = "Enchant Weapon - Crusader", spellID = 20034,
    reagents = { { itemID = SHARD, count = 4 }, { itemID = ORB, count = 2 } } },
  [FIERY] = { label = "Enchant Weapon - Fiery Weapon", spellID = 13898,
    reagents = { { itemID = SHARD, count = 4 }, { itemID = WATER, count = 1 } } },
  [AGILITY] = { label = "Enchant Weapon - Agility", spellID = 23800,
    reagents = { { itemID = SHARD, count = 6 } } },
  [SHIELD] = { label = "Enchant Shield - Greater Spirit", spellID = 13905,
    reagents = { { itemID = BOUND, count = 1 } } },
  [FLASK] = { label = "Flask of the Titans", createdItemID = FLASK, reagents = { { itemID = POTION, count = 1 } } },
}
local bags = {}
_G.C_Item = { GetItemCount = function(id) return bags[id] or 0 end }
_G.GetItemInfo = function(id)
  return "item" .. id, nil, 1, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil, id == BOUND and 1 or 0
end

local wire, online, guild
local function world()
  wire, bags = {}, {}
  online = { ["Caio Bianchi"] = true, ["Tizio Rossi"] = true, ["Sempronio Neri"] = true }
  guild = { ["Caio Bianchi"] = true, ["Tizio Rossi"] = true, ["Sempronio Neri"] = true }
end

local players = {}
local function player(name)
  local p = { name = name, events = {}, chat = {} }
  _G.RecipeRegistry = {
    BUILD_CHANNEL = "release",
    NewModule = function()
      return { RegisterEvent = function() end, RegisterMessage = function() end,
        SendMessage = function(_, message, what, order)
          if message == "RR_ORDER_ASK" then p.events[#p.events + 1] = { what = what, order = order } end
        end,
        ScheduleTimer = function() return {} end, CancelTimer = function() end }
    end,
    Data = {
      GetPlayerKey = function() return name end,
      GetRecipeDisplayInfo = function(_, key)
        local r = RECIPES[key]
        return r and { recipeKey = key, label = r.label, spellID = r.spellID, createdItemID = r.createdItemID,
          reagents = r.reagents } or nil
      end,
      EnsureRecipeReagents = function(_, info) return info end,
    },
    db = { profile = { orders = {} } },
  }
  _G.RecipeRegistryOrdersDB = nil
  for _, file in ipairs({ "Core/Compat.lua", "Orders/ShoppingPlanner.lua", "Orders/ShoppingList.lua",
    "Orders/MailCodec.lua", "Orders/OrderStates.lua", "Orders/MailPlan.lua", "Orders/OrderStore.lua",
    "Orders/OrderAsk.lua" }) do dofile(file) end
  local A = _G.RecipeRegistry
  A.ShoppingList:OnInitialize()
  A.OrderStore:OnInitialize()
  A.OrderAsk:SetApi({
    PlayerKey = function() return name end,
    MemberKey = function(n) return n end,
    Online = function(key) return online[key] == true end,
    InGuild = function(key) return guild[key] == true end,
    Send = function(to, payload) wire[#wire + 1] = { from = name, to = to, payload = payload } return true end,
    Chat = function(to, text) p.chat[#p.chat + 1] = { to = to, text = text } end,
    RecipeLink = function(key) return RECIPES[key] and ("[" .. RECIPES[key].label .. "]") end,
  })
  p.addon, p.store, p.list, p.ask = A, A.OrderStore, A.ShoppingList, A.OrderAsk
  players[name] = p
  return p
end

-- Consegna quello che c'e' sul filo, risposte comprese. drop: quali buttare.
local function deliver(drop)
  local count = 0
  while #wire > 0 do
    local message = table.remove(wire, 1)
    if not (drop and drop(message)) and players[message.to] and online[message.to] then
      count = count + 1
      players[message.to].ask:Receive(message.from, message.payload)
    end
  end
  return count
end

local function phases(p)
  local out = {}
  for i, state in ipairs(p.list:RowStates()) do out[i] = tostring(state.phase) end
  return table.concat(out, ",")
end

-- ------------------------------------------------------------ una richiesta sola

print("== quattro enchant e un flask, un Ask ==")
world()
local caio, tizio = player("Caio Bianchi"), player("Tizio Rossi")
caio.list:OrderFrom(CRUSADER, "Enchanting", "Tizio Rossi", 2)
caio.list:OrderFrom(FIERY, "Enchanting", "Tizio Rossi", 1)
caio.list:OrderFrom(AGILITY, "Enchanting", "Tizio Rossi", 1)
caio.list:OrderFrom(FLASK, "Alchemy", "Tizio Rossi", 1)
caio.list:OrderFrom(FIERY, "Enchanting", "Sempronio Neri", 1)
t("da chiedere a Tizio: quattro righe, flask compreso", #caio.list:AskRows("Tizio Rossi"), 4)
local created = caio.ask:Ask("Tizio Rossi")
t("un ordine solo", #created, 1)
local out = created[1]
t("un sussurro in chat solo", #caio.chat, 1)
t("a Tizio", caio.chat[1].to, "Tizio Rossi")
t("un messaggio dell'addon solo", #wire, 1)
t("in attesa di risposta", out.status, "asked")
t("con tutte le righe", #out.lines, 4)
t("un enchant c'e': tutto a mano", out.mode, "trade")
t("e i materiali sommati: 8 + 4 + 6 shard", out.materials[SHARD], 18)
t("le righe restano in lista, chieste", phases(caio), "asked,asked,asked,asked,nil")
t("niente in coda per la posta", #caio.store:PendingJobs(), 0)
t("chiederlo due volte: niente da chiedere", select(2, caio.ask:Ask("Tizio Rossi")), "nothing")
t("i materiali contano ancora nella spesa", (caio.list:GetItemNeed(SHARD)), 22)

deliver()
local inc = tizio.store:List("in")[1]
t("Tizio la riceve", inc and inc.status, "asked")
t("e lo si avvisa, una volta", #tizio.events == 1 and tizio.events[1].what, "new")
t("sa quanti craft", inc.lines[1].qty, 2)
t("e che si consegna a mano", inc.mode, "trade")
t("e cosa porta Caio", inc.bring[SHARD], 18)
t("e' da rispondere", tizio.store:PendingKind(inc), "answer")
t("e conta nel promemoria", tizio.store:PendingWork().mine, 1)
t("Caio sa che e' arrivata", out.heard, true)
t("e non ripete", out.tell, nil)
t("non risposta non e' un silenzio", (function() clock = clock + 60 return caio.ask:IsSilent(out) end)(), false)

print("\n== le righe chieste non si cambiano ==")
local row = caio.list:GetEntries()[1]
t("quantita'", caio.list:SetQuantity(row, 9), false)
t("artigiano", caio.list:SetCrafter(row, "Sempronio Neri").crafter, "Tizio Rossi")
t("chi mette un materiale", select(2, caio.list:SetReagentSource(row, SHARD, "crafter")), "asked")
local more = caio.list:OrderFrom(CRUSADER, "Enchanting", "Tizio Rossi", 1)
t("un altro Crusader e' una riga nuova", more ~= row and more.qty, 1)
t("che si chiede da sola", #caio.list:AskRows("Tizio Rossi"), 1)
caio.list:Remove(more)
caio.list:SaveList("Enchants")
t("una lista salvata non si porta dietro la richiesta", caio.list:FindSavedList("Enchants").entries[1].asked, nil)

print("\n== Accept, materiali, craft, fatto ==")
t("Tizio accetta", tizio.ask:Answer(inc.key, true), true)
t("il suo ordine aspetta i materiali", tizio.store:PendingKind(inc), "materials")
deliver()
t("Caio lo sa", out.status, "accepted")
t("e lo si avvisa", caio.events[#caio.events].what, "accepted")
t("le righe lo dicono", phases(caio), "accepted,accepted,accepted,accepted,nil")
t("Given", caio.ask:Given(out.key), true)
t("le righe chieste escono dalla lista", #caio.list:GetEntries(), 1)
deliver()
t("Tizio: materiali arrivati", inc.status, "materials")
t("quelli dell'ordine, riservati a lui", inc.arrived[SHARD], 18)
tizio.store:RecordCraft(inc.key, CRUSADER, 2)
tizio.store:RecordCraft(inc.key, FIERY, 1)
tizio.store:RecordCraft(inc.key, AGILITY, 1)
t("manca il flask", tizio.store:AllCrafted(inc), false)
tizio.store:RecordCraft(inc.key, FLASK, 1)
t("tutto fatto", tizio.store:AllCrafted(inc), true)
t("Mark as traded", tizio.store:HandOver(inc.key), true)
deliver()
t("si chiude anche da Caio, da solo", out.status .. "/" .. out.closedFrom, "closed/delivered")
t("nessuno ha piu' niente da dire", tostring(out.tell) .. "/" .. tostring(inc.tell), "nil/nil")

-- ------------------------------------------------------------ solo oggetti

print("\n== solo oggetti: a mano o per posta ==")
world(); caio, tizio = player("Caio Bianchi"), player("Tizio Rossi")
local flask = caio.list:OrderFrom(FLASK, "Alchemy", "Tizio Rossi", 2)
out = caio.ask:Ask("Tizio Rossi")[1]
t("si chiede come il resto", out.status .. "/" .. out.mode, "asked/mail")
t("la riga e' sua", flask.asked, out.key)
deliver()
inc = tizio.store:List("in")[1]
t("Tizio puo' anche spedirlo", inc.mode, "mail")
tizio.ask:Answer(inc.key, true); deliver()
caio.ask:Given(out.key); deliver()
tizio.store:RecordCraft(inc.key, FLASK, 2); deliver()
t("si mette in posta", tizio.store:Deliver(inc.key, { [FLASK] = 2 }), true)
local job = tizio.store:JobsFor(inc.key)[1]
t("a Caio", job.to, "Caio Bianchi")
tizio.store:MarkSent(job); deliver()
t("spedito: da Tizio e' chiuso", inc.status, "closed")
t("Caio sa che arriva", out.status .. tostring(out.onTheWay), "senttrue")
t("e lo si avvisa", caio.events[#caio.events].what, "mailed")
local delivery = { sender = "Tizio Rossi", attachments = { [FLASK] = 2 },
  marker = { kind = "delivery", orderId = out.id, batch = 1, of = 1, items = { [FLASK] = 2 } } }
delivery.marker.kind = _G.RecipeRegistry.OrdersMailCodec.KIND_DELIVERY
caio.store:RecordMail(delivery)
t("lo chiude la busta", out.status .. "/" .. out.closedFrom, "closed/delivered")

print("\n== la busta arriva prima del messaggio ==")
world(); caio, tizio = player("Caio Bianchi"), player("Tizio Rossi")
caio.list:OrderFrom(FLASK, "Alchemy", "Tizio Rossi", 1)
out = caio.ask:Ask("Tizio Rossi")[1]; deliver()
inc = tizio.store:List("in")[1]
tizio.ask:Answer(inc.key, true); deliver()
delivery.marker.orderId = out.id
caio.store:RecordMail(delivery)
t("chiuso", out.status, "closed")
t("e la riga non torna da chiedere", #caio.list:GetEntries(), 0)

print("\n== il risultato a un alt ==")
world(); caio, tizio = player("Caio Bianchi"), player("Tizio Rossi")
local toAlt = caio.list:OrderFrom(FLASK, "Alchemy", "Tizio Rossi", 1)
toAlt.recipient = "Caietto Bianchi"
caio.list:OrderFrom(CRUSADER, "Enchanting", "Tizio Rossi", 1)
created = caio.ask:Ask("Tizio Rossi")
t("due ordini, uno per destinatario", #created, 2)
t("ma un sussurro solo", #caio.chat, 1)
deliver()
local recipients = {}
for _, order in ipairs(tizio.store:List("in")) do recipients[order.mode] = tostring(order.recipient) end
t("il flask va all'alt", recipients.mail, "Caietto Bianchi")
t("l'enchant no", recipients.trade, "nil")
wire = {}
tizio.ask:Receive("Caio Bianchi", { v = 1, k = "ask", f = "out", id = "ZZZZ", s = "ask", l = { { FLASK, 1 } }, r = "a;b" })
t("un destinatario rotto non si prende", tizio.store:GetOrder("in:Caio Bianchi:ZZZZ").recipient, nil)

-- ------------------------------------------------------------ i no

print("\n== Decline ==")
world(); caio, tizio = player("Caio Bianchi"), player("Tizio Rossi")
caio.list:OrderFrom(CRUSADER, "Enchanting", "Tizio Rossi", 1)
caio.list:OrderFrom(FIERY, "Enchanting", "Tizio Rossi", 1)
out = caio.ask:Ask("Tizio Rossi")[1]
deliver()
inc = tizio.store:List("in")[1]
t("Tizio rifiuta", tizio.ask:Answer(inc.key, false), true)
t("per lui e' finita", inc.status .. "/" .. inc.closedFrom, "closed/declined")
deliver()
t("Caio lo sa", out.status .. "/" .. out.closedFrom, "closed/declined")
t("le righe restano, e lo dicono", phases(caio), "declined,declined")
row = caio.list:GetEntries()[1]
t("si puo' scegliere un altro", caio.list:SetCrafter(row, "Sempronio Neri").crafter, "Sempronio Neri")
t("e la riga e' come nuova", phases(caio), "nil,declined")
t("o richiederlo a lui", #caio.list:AskRows("Tizio Rossi"), 1)

print("\n== Caio ci ripensa ==")
world(); caio, tizio = player("Caio Bianchi"), player("Tizio Rossi")
caio.list:OrderFrom(CRUSADER, "Enchanting", "Tizio Rossi", 1)
out = caio.ask:Ask("Tizio Rossi")[1]
deliver()
inc = tizio.store:List("in")[1]
tizio.ask:Answer(inc.key, true); deliver()
t("ritira", caio.store:Cancel(out.key), true)
t("la riga resta una, libera", #caio.list:GetEntries() .. phases(caio), "1nil")
deliver()
t("Tizio lo sa", inc.closedFrom, "withdrawn")
t("e lo si avvisa", tizio.events[#tizio.events].what, "withdrawn")

print("\n== Tizio rinuncia dopo aver detto si' ==")
world(); caio, tizio = player("Caio Bianchi"), player("Tizio Rossi")
caio.list:OrderFrom(CRUSADER, "Enchanting", "Tizio Rossi", 1)
out = caio.ask:Ask("Tizio Rossi")[1]
deliver(); inc = tizio.store:List("in")[1]
tizio.ask:Answer(inc.key, true); deliver()
t("puo' ancora dire di no", tizio.ask:CanDecline(inc), true)
caio.ask:Given(out.key); deliver()
t("con i materiali in mano no: c'e' Refuse", tizio.ask:CanDecline(inc), false)

-- ------------------------------------------------------------ messaggi persi

print("\n== il filo perde i messaggi ==")
world(); caio, tizio = player("Caio Bianchi"), player("Tizio Rossi")
caio.list:OrderFrom(CRUSADER, "Enchanting", "Tizio Rossi", 1)
out = caio.ask:Ask("Tizio Rossi")[1]
deliver(function() return true end)
t("la richiesta non e' arrivata", #tizio.store:List("in"), 0)
t("Caio la tiene da mandare", out.tell, "ask")
caio.ask:Pump(); deliver(function(m) return m.payload.k == "ack" end)
t("riprova: arriva, ma si perde l'ack", #tizio.store:List("in"), 1)
caio.ask:Pump(); deliver()
t("la terza volta e' la stessa, non un'altra", #tizio.store:List("in"), 1)
t("e Tizio e' avvisato una volta sola", #tizio.events, 1)
t("Caio smette", out.tell, nil)
t("in chat una riga sola", #caio.chat, 1)
inc = tizio.store:List("in")[1]
online["Caio Bianchi"] = false
tizio.ask:Answer(inc.key, true); deliver()
t("Caio e' uscito: la risposta aspetta", inc.tell, "received")
for _ = 1, 5 do tizio.ask:Pump() end
t("e non si sussurra a chi non c'e'", #wire, 0)
online["Caio Bianchi"] = true
tizio.ask:Pump(); deliver()
t("quando torna la riceve", out.status, "accepted")

world(); caio, tizio = player("Caio Bianchi"), player("Tizio Rossi")
caio.list:OrderFrom(CRUSADER, "Enchanting", "Tizio Rossi", 1)
out = caio.ask:Ask("Tizio Rossi")[1]
wire = {}
for _ = 1, 10 do caio.ask:Pump() end
t("a chi non risponde mai si riprova poche volte", #wire, 2)
clock = clock + 8 * 24 * 3600
caio.ask:Pump()
t("e dopo una settimana basta", out.tell, nil)

print("\n== dall'altra parte l'addon non c'e' ==")
world(); caio = player("Caio Bianchi"); players["Tizio Rossi"] = nil
caio.list:OrderFrom(CRUSADER, "Enchanting", "Tizio Rossi", 1)
out = caio.ask:Ask("Tizio Rossi")[1]
deliver()
t("appena chiesto non si sa", caio.ask:IsSilent(out), false)
clock = clock + 31
t("dopo mezzo minuto tace", caio.ask:IsSilent(out), true)
t("e si va avanti a mano", caio.ask:Given(out.key), true)
t("l'ordine resta da segnare come ricevuto", out.status, "sent")

-- ------------------------------------------------------------ i materiali

print("\n== i materiali per posta ==")
world(); caio, tizio = player("Caio Bianchi"), player("Tizio Rossi")
caio.list:OrderFrom(CRUSADER, "Enchanting", "Tizio Rossi", 1)
caio.list:OrderFrom(FIERY, "Enchanting", "Tizio Rossi", 1)
out = caio.ask:Ask("Tizio Rossi")[1]
deliver(); inc = tizio.store:List("in")[1]
bags = { [SHARD] = 8, [ORB] = 2, [WATER] = 1 }
t("prima del si' non partono", caio.ask:CanMail(out), false)
tizio.ask:Answer(inc.key, true); deliver()
t("dopo il si', con tutto in borsa", caio.ask:CanMail(out), true)
t("alla cassetta la finestra si apre anche per lui", #caio.ask:Mailable(), 1)
bags[WATER] = 0
t("se a una riga manca qualcosa no", caio.ask:CanMail(out), false)
bags[WATER] = 1
t("in coda", caio.ask:QueueMaterials(out.key), true)
t("una busta sola per le due righe", #caio.store:PendingJobs(), 1)
t("con tutti gli shard", caio.store:PendingJobs()[1].items[SHARD], 8)
t("e le righe sono uscite", #caio.list:GetEntries(), 0)
caio.store:SetEnvelopes(caio.store:PendingJobs()[1], { { items = out.materials } })
caio.store:MarkSent(caio.store:PendingJobs()[1], 1)
t("partita", out.status, "sent")
tizio.store:RecordMail({ sender = "Caio Bianchi", attachments = out.materials,
  marker = { kind = "mat", orderId = out.id, batch = 1, of = 1, items = out.materials, lines = out.lines, mode = "trade" } })
t("per Tizio e' lo stesso ordine", #tizio.store:List("in"), 1)
t("con i materiali", inc.status, "materials")

print("\n== annullata con la busta ancora in coda ==")
world(); caio, tizio = player("Caio Bianchi"), player("Tizio Rossi")
caio.list:OrderFrom(CRUSADER, "Enchanting", "Tizio Rossi", 1)
out = caio.ask:Ask("Tizio Rossi")[1]
deliver(); inc = tizio.store:List("in")[1]
tizio.ask:Answer(inc.key, true); deliver()
bags = { [SHARD] = 4, [ORB] = 2 }
caio.ask:QueueMaterials(out.key)
t("si annulla", caio.store:Cancel(out.key), true)
t("la riga torna, una", #caio.list:GetEntries(), 1)
deliver()
t("e Tizio lo sa", inc.closedFrom, "withdrawn")

print("\n== l'artigiano comincia senza che nessuno abbia cliccato Given ==")
world(); caio, tizio = player("Caio Bianchi"), player("Tizio Rossi")
caio.list:OrderFrom(CRUSADER, "Enchanting", "Tizio Rossi", 2)
out = caio.ask:Ask("Tizio Rossi")[1]
deliver(); inc = tizio.store:List("in")[1]
tizio.ask:Answer(inc.key, true); deliver()
tizio.store:RecordCraft(inc.key, CRUSADER, 1); deliver()
t("i materiali li ha: la riga esce", out.status .. #caio.list:GetEntries(), "sent0")
t("Caio dice ricevuto", caio.store:Close(out.key, "Marked as received"), true)
deliver()
t("e si chiude anche da Tizio", inc.status .. "/" .. inc.closedFrom, "closed/shipped")

print("\n== i materiali li mette tutti l'artigiano ==")
world(); caio, tizio = player("Caio Bianchi"), player("Tizio Rossi")
caio.list:OrderFrom(SHIELD, "Enchanting", "Tizio Rossi", 1)
out = caio.ask:Ask("Tizio Rossi")[1]
deliver(); inc = tizio.store:List("in")[1]
t("Tizio lo vede", inc.crafterSupplies[BOUND], true)
tizio.ask:Answer(inc.key, true); deliver()
t("niente da portare: la riga ha finito", out.status .. #caio.list:GetEntries(), "sent0")
t("e lui puo' craftare subito", tizio.store:PendingKind(inc), "craft")

-- ------------------------------------------------------------ non fidarsi

print("\n== messaggi che non si prendono ==")
world(); caio, tizio = player("Caio Bianchi"), player("Tizio Rossi")
local function ask(id, over)
  local payload = { v = 1, k = "ask", f = "out", id = id, s = "ask", l = { { CRUSADER, 1 } }, m = {}, p = {} }
  for key, value in pairs(over or {}) do payload[key] = value end
  return payload
end
guild["Ignoto Grigi"] = nil
tizio.ask:Receive("Ignoto Grigi", ask("AAAA"))
t("da fuori gilda", #tizio.store:List("in"), 0)
tizio.ask:Receive("Caio Bianchi", ask("AAAB", { l = {} }))
tizio.ask:Receive("Caio Bianchi", ask("AAAC", { l = { { 0, 1 } } }))
tizio.ask:Receive("Caio Bianchi", ask("AAAD", { l = { { CRUSADER, 1e9 } } }))
tizio.ask:Receive("Caio Bianchi", ask("AAAE", { m = { { "x", 1 } } }))
tizio.ask:Receive("Caio Bianchi", ask("troppo lungo"))
tizio.ask:Receive("Caio Bianchi", "ciao")
t("rovinati", #tizio.store:List("in"), 0)
for i = 1, 9 do tizio.ask:Receive("Caio Bianchi", ask("AB" .. i)) end
t("a raffica: poche per volta", #tizio.store:List("in"), 5)
caio.list:OrderFrom(CRUSADER, "Enchanting", "Tizio Rossi", 1)
out = caio.ask:Ask("Tizio Rossi")[1]
caio.ask:Receive("Sempronio Neri", { v = 1, k = "tell", f = "in", id = out.id, s = "received" })
t("un altro non risponde al posto di Tizio", out.status, "asked")
local mail = caio.store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = FLASK, qty = 1 } } })
caio.ask:Receive("Tizio Rossi", { v = 1, k = "tell", f = "in", id = mail.id, s = "declined" })
t("un ordine per posta non si tocca da qui", mail.status, "queued")

print("\n== la riga di chat ==")
local one = caio.ask:ChatText({ { recipeKey = CRUSADER, qty = 1 } })
t("uno: come prima", one, "Hi! Could you craft [Enchant Weapon - Crusader] for me when you have time? Thanks!")
t("due", caio.ask:ChatText({ { recipeKey = CRUSADER, qty = 2 }, { recipeKey = FIERY, qty = 1 } }),
  "Hi! Could you do these for me when you have time? 2x [Enchant Weapon - Crusader], [Enchant Weapon - Fiery Weapon]. Thanks!")
local many = {}
for i = 1, 30 do many[i] = { recipeKey = CRUSADER, qty = 1 } end
local long = caio.ask:ChatText(many)
t("tanti: entro il limite della chat", #long <= 255, true)
t("e dice quanti altri", long:match("and (%d+) more%. Thanks!$") ~= nil, true)

print("\n== liste lunghe e offline ==")
world(); caio = player("Caio Bianchi")
for i = 1, 12 do
  RECIPES[-900000 - i] = { label = "Enchant " .. i, spellID = 900000 + i, reagents = { { itemID = SHARD, count = 1 } } }
  caio.list:OrderFrom(-900000 - i, "Enchanting", "Tizio Rossi", 1)
end
online["Tizio Rossi"] = false
t("offline non si chiede", select(2, caio.ask:Ask("Tizio Rossi")), "offline")
t("e le righe restano com'erano", caio.list:IsAsked(caio.list:GetEntries()[1]), false)
online["Tizio Rossi"] = true
created = caio.ask:Ask("Tizio Rossi")
t("dodici ricette, un ordine", #created == 1 and #created[1].lines, 12)
t("ma in una busta non ci stanno", created[1].noMail, true)
t("Clear lascia le righe chieste", caio.list:Clear() and #caio.list:GetEntries(), 12)

print(fails == 0 and "\nTUTTO OK" or ("\nFALLITI: " .. fails))
os.exit(fails == 0 and 0 or 1)
