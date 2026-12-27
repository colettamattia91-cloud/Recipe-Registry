-- La fase 3 degli ordini, la parte senza gioco: il marcatore che dice a chi va
-- il risultato e come, il conto dei craft, la consegna, e il bottone "Craft
-- next" (Orders/Crafting.lua) contro un C_TradeSkillUI finto.
--
-- La forma del finto viene da TradeSkillUIDocumentation di Forever (build
-- 71542) e da come TSM 4.15.14 lancia i craft su Forever (CraftRecipe con
-- spell e numero di volte, conto da UNIT_SPELLCAST_SUCCEEDED).

local fails = 0
local function t(label, got, want)
  local ok = (got == want)
  if not ok then fails = fails + 1 end
  print(string.format("%-4s %-62s %s", ok and "ok" or "FAIL", label, tostring(got)))
end

local RECIPES = {
  -- Major Healing Potion: un pezzo a craft
  [13446] = { label = "Major Healing Potion", spellID = 17556, createdItemID = 13446, numCreated = 1,
    professionName = "Alchemy" },
  -- un oggetto che ne fa cinque a craft
  [15997] = { label = "Thorium Shells", spellID = 19800, createdItemID = 15997, numCreated = 5,
    professionName = "Engineering" },
  -- un incantamento: niente oggetto
  [-20015] = { label = "Enchant Cloak - Superior Defense", spellID = 20015, professionName = "Enchanting",
    directEnchant = true },
  -- una ricetta di cui il registro non sa lo spell
  [424242] = { label = "Mystery", createdItemID = 424242, numCreated = 1, professionName = "Alchemy" },
}

local function freshAddon()
  _G.RecipeRegistry = {
    NewModule = function()
      return { RegisterEvent = function() end, RegisterMessage = function() end, SendMessage = function() end }
    end,
    Data = { GetPlayerKey = function() return "Tizio Rossi" end },
  }
  _G.RecipeRegistryOrdersDB = nil
  dofile("Orders/MailCodec.lua")
  dofile("Orders/OrderStates.lua")
  dofile("Orders/MailPlan.lua")
  dofile("Orders/OrderStore.lua")
  local Addon = _G.RecipeRegistry
  -- la lista della spesa, ridotta a quello che il bottone usa
  local entries = {}
  Addon.ShoppingList = {
    CHANGED_MESSAGE = "RR_SHOPPING_LIST_CHANGED",
    GetEntries = function() return entries end,
    SetQuantity = function(self, entry, qty)
      if qty <= 0 then
        for i = #entries, 1, -1 do if entries[i] == entry then table.remove(entries, i) end end
      else
        entry.qty = qty
      end
      return true
    end,
  }
  dofile("Orders/Crafting.lua")
  Addon.OrderStore:OnInitialize()
  return Addon, entries
end

-- Il gioco finto: cosa e' aperto, cosa si sa, quanto basta.
local function fakeApi()
  local game = { open = nil, learned = {}, craftable = {}, crafted = {}, selected = nil, combat = false,
    casting = false, known = {}, bags = {} }
  local api = {}
  function api.OpenProfession() return game.open end
  function api.Learned(spellID) return game.learned[spellID] == true end
  function api.CraftableCount(spellID) return game.craftable[spellID] or 0 end
  function api.Craft(spellID, count) game.crafted[#game.crafted + 1] = { spellID = spellID, count = count } end
  function api.IsCasting() return game.casting end
  function api.InCombat() return game.combat end
  function api.PlayerKey() return "Tizio Rossi" end
  function api.KnownBy(recipeKey) return game.known[recipeKey] or {} end
  function api.RecipeInfo(recipeKey) return RECIPES[recipeKey] end
  function api.OpenSpellName(profession) return ({ Alchemy = "Alchemy", Engineering = "Engineering",
    Mining = "Smelting", Enchanting = "Enchanting" })[profession] end
  function api.BagCount(itemID) return game.bags[itemID] or 0 end
  return game, api
end

local Addon, entries = freshAddon()
local Codec, Store = Addon.OrdersMailCodec, Addon.OrderStore

print("== il marcatore: a chi va, e come ==")
local line = Codec.Encode({ orderId = "ab12", kind = "req", lines = { { recipeKey = 13446, qty = 2 } },
  recipient = "Caio Alt", mode = "trade" })
local m = Codec.Decode(line)
t("il destinatario si rilegge, con lo spazio", m and m.recipient, "Caio Alt")
t("di persona", m and m.mode, "trade")
m = Codec.Decode(Codec.Encode({ orderId = "ab12", kind = "req", lines = { { recipeKey = 13446, qty = 2 } } }))
t("senza campi: per posta", m and m.mode, "mail")
t("senza campi: a chi ordina", m and m.recipient, nil)
t("un nome col punto e virgola non si scrive", (Codec.Encode({ orderId = "ab12", kind = "req",
  lines = { { recipeKey = 1, qty = 1 } }, recipient = "Caio;k=ret" })), nil)
t("un nome con la barra non si scrive", (Codec.Encode({ orderId = "ab12", kind = "req",
  lines = { { recipeKey = 1, qty = 1 } }, recipient = "Caio|r" })), nil)
local old = "RR1;o=ab12;k=req;r=13446x2;b=0/0;i="
old = old .. ";h=" .. (Codec.Encode({ orderId = "ab12", kind = "req", lines = { { recipeKey = 13446, qty = 2 } } })):match("h=(%x+)$")
t("un marcatore della fase 2 si legge ancora", Codec.Decode(old) ~= nil, true)

print("\n== l'ordine: destinatario e modo ==")
local order, why = Store:CreateOutgoing({ crafter = "Caio Bianchi", lines = { { recipeKey = 13446, qty = 2 } },
  recipient = "Tizio Alt" })
t("all'alt", order and order.recipient, "Tizio Alt")
t("per posta", order and order.mode, "mail")
order = Store:CreateOutgoing({ crafter = "Caio Bianchi", lines = { { recipeKey = 13446, qty = 2 } },
  recipient = "Tizio Rossi" })
t("a me stesso: nessun destinatario", order and order.recipient, nil)
order, why = Store:CreateOutgoing({ crafter = "Caio Bianchi", lines = { { recipeKey = 13446, qty = 2 } },
  recipient = "Caio Bianchi" })
t("all'artigiano: no", why, "invalid-recipient")
order, why = Store:CreateOutgoing({ crafter = "Caio Bianchi", lines = { { recipeKey = 13446, qty = 2 } },
  recipient = "A;b" })
t("un nome rotto: no", why, "invalid-recipient")
order = Store:CreateOutgoing({ crafter = "Caio Bianchi", lines = { { recipeKey = -20015, qty = 1 } }, mode = "trade" })
t("di persona", order and order.mode, "trade")

print("\n== i personaggi dell'account ==")
Store:NoteCharacter("Tizio Rossi", "Forever", "Alliance")
Store:NoteCharacter("Tizio Alt", "Forever", "Alliance")
Store:NoteCharacter("Tizio Orco", "Forever", "Horde")
Store:NoteCharacter("Tizio Lontano", "Altrove", "Alliance")
Store:NoteCharacter("Rotto;nome", "Forever", "Alliance")
local alts = Store:Alts("Tizio Rossi", "Forever", "Alliance")
t("solo l'alt dello stesso reame e fazione", table.concat(alts, ","), "Tizio Alt")
_G.RecipeRegistryOrdersDB.characters["Bad|name"] = { realm = "Forever", faction = "Alliance" }
Store:Load()
t("un nome rotto salvato si scarta", Store.db.characters["Bad|name"], nil)
t("gli altri restano", Store.db.characters["Tizio Alt"] ~= nil, true)
Store:NoteCharacter("Tizio Alt", "", "")
t("un reame vuoto all'avvio non cancella quello noto", Store.db.characters["Tizio Alt"].realm, "Forever")
t("ne' la fazione", Store.db.characters["Tizio Alt"].faction, "Alliance")
Store:NoteCharacter("Tizio Nuovo", "", "Alliance")
alts = Store:Alts("Tizio Rossi", "Forever", "Alliance")
t("reame non ancora noto: e' un alt (Forever, 27/12)", table.concat(alts, ","), "Tizio Alt,Tizio Nuovo")
alts = Store:Alts("Tizio Rossi", "", "Alliance")
t("e se non lo so io, vale lo stesso", table.concat(alts, ","), "Tizio Alt,Tizio Lontano,Tizio Nuovo")

-- Un ordine ricevuto, come lo crea la cassetta.
local function receive(id, lines, extra)
  local spec = { orderId = id, kind = "req", lines = lines }
  for k, v in pairs(extra or {}) do spec[k] = v end
  local result = Store:RecordMail({ sender = "Caio Bianchi", marker = Codec.Decode(Codec.Encode(spec)), attachments = {} })
  return result and result.order
end

print("\n== il conto dei craft ==")
local inc = receive("cr01", { { recipeKey = 13446, qty = 3 }, { recipeKey = 15997, qty = 2 } }, { recipient = "Caio Alt" })
t("ricevuto con il destinatario", inc.recipient, "Caio Alt")
t("mancano 3", Store:Remaining(inc, 13446), 3)
t("un craft", Store:RecordCraft(inc.key, 13446, 1), true)
t("in lavorazione", inc.status, "crafting")
t("ne mancano 2", Store:Remaining(inc, 13446), 2)
local before = #inc.history
Store:RecordCraft(inc.key, 13446, 1)
t("un pezzo non scrive la storia", #inc.history, before)
Store:RecordCraft(inc.key, 13446, 1)
t("la ricetta finita si'", inc.history[#inc.history].what, "One recipe crafted")
t("non tutto", Store:AllCrafted(inc), false)
Store:RecordCraft(inc.key, 15997, 2)
t("tutto", Store:AllCrafted(inc), true)
t("e lo scrive", inc.history[#inc.history].what, "Everything crafted")
t("oltre il chiesto: resta zero", Store:Remaining(inc, 15997), 0)
t("un ordine mio non si conta", Store:RecordCraft("out:nope", 13446, 1), false)
local refusedOrder = receive("cr09", { { recipeKey = 13446, qty = 1 } })
Store:Refuse(refusedOrder.key)
t("un ordine rifiutato non si conta", Store:RecordCraft(refusedOrder.key, 13446, 1), false)

print("\n== la consegna ==")
t("in coda all'alt", Store:Deliver(inc.key, { [13446] = 3, [15997] = 10 }), true)
local job = Store:JobsFor(inc.key)[1]
t("tipo", job and job.kind, "dlv")
t("all'alt", job and job.to, "Caio Alt")
local ok
ok, why = Store:Deliver(inc.key, { [13446] = 3 })
t("due volte no", why, "queued")
Store:MarkSent(job, nil)
t("partita: spedito: chiuso da solo", inc.status, "closed")
t("partita: spedito", inc.closedFrom, "shipped")
ok, why = Store:Deliver(inc.key, { [13446] = 3 })
t("spedito non si rispedisce", why, "not-allowed")
local direct = receive("cr02", { { recipeKey = 13446, qty = 1 } })
t("da ricevuto si spedisce anche senza craft visti", Store:Deliver(direct.key, { [13446] = 1 }), true)
t("a chi ha ordinato", Store:JobsFor(direct.key)[1].to, "Caio Bianchi")
ok, why = Store:Deliver(direct.key, {})
t("niente da spedire: no", why == "nothing" or why == "queued", true)
local trade = receive("cr03", { { recipeKey = -20015, qty = 1 } }, { mode = "trade" })
ok, why = Store:Deliver(trade.key, { [1] = 1 })
t("di persona: niente posta", why, "trade")
t("consegnato a mano", Store:HandOver(trade.key), true)
t("spedito: chiuso da solo", trade.status, "closed")
t("spedito", trade.closedFrom, "shipped")

print("\n== per la storia ==")
t("quello che e' partito resta sull'ordine", inc.shipped and inc.shipped[15997], 10)
t("tutto", inc.shipped and inc.shipped[13446], 3)
t("a mano: lo dice", trade.handedOver, true)
t("niente partito, niente elenco", next(trade.shipped or {}), nil)
Store:Close(inc.key)
t("chiuso da spedito", inc.closedFrom, "shipped")
t("e' nella storia", Store:History()[1] == inc, true)
t("un aperto no", (function() for _, o in ipairs(Store:History()) do if o == direct then return true end end return false end)(), false)

-- ------------------------------------------------------------ il bottone

local function freshCrafting()
  Addon, entries = freshAddon()
  Store = Addon.OrderStore
  local game, api = fakeApi()
  Addon.Crafting:SetApi(api)
  return Addon.Crafting, game
end

print("\n== cosa fare: prima gli ordini, dal piu' vecchio ==")
local C, game = freshCrafting()
entries[1] = { recipeKey = 15997, qty = 4 }
local first = receive("od01", { { recipeKey = 13446, qty = 2 } })
first.createdAt = 100
local second = receive("od02", { { recipeKey = 13446, qty = 5 } })
second.createdAt = 200
local targets = C:Targets(nil)
t("tre cose da fare", #targets, 3)
t("prima l'ordine vecchio", targets[1].orderKey, first.key)
t("poi il nuovo", targets[2].orderKey, second.key)
t("poi la lista", targets[3].kind, "list")
t("solo la lista", #C:Targets("list"), 1)
t("solo gli ordini", #C:Targets("orders"), 2)
t("un ordine solo", C:Targets(second.key)[1].orderKey, second.key)
entries[2] = { recipeKey = 13446, qty = 2, crafter = "Caio Bianchi" }
entries[3] = { recipeKey = 13444, qty = 3, crafter = "Tizio Rossi" }
t("la riga di un compagno non si crafta qui", #C:Targets("list"), 2)
t("la mia si'", C:Targets("list")[2].entry == entries[3], true)
local one = C:Targets(entries[3])
t("una riga sola: solo lei", #one, 1)
t("con i suoi craft", one[1] and one[1].remaining, 3)
t("la riga di un compagno da sola: niente", #C:Targets(entries[2]), 0)
entries[2], entries[3] = nil, nil

print("\n== il piano ==")
local plan = C:Plan("list")
t("nessuno sa fare niente", plan.state, "nothing")
game.known[15997] = { "Engineering" }
plan = C:Plan("list")
t("so farlo, mestiere chiuso: aprirlo", plan.state, "open")
t("quale", plan.profession, "Engineering")
t("con lo spell del mestiere", plan.openSpell, "Engineering")
game.open = "Alchemy"
t("aperto un altro: aprire il giusto", C:Plan("list").state, "open")
game.open = "Engineering"
game.learned[19800] = true
t("aperto, niente materiali", C:Plan("list").state, "materials")
game.craftable[19800] = 10
plan = C:Plan("list")
t("pronto", plan.state, "ready")
t("quanti: quelli in lista", plan.count, 4)
game.craftable[19800] = 3
t("quanti: quelli che bastano", C:Plan("list").count, 3)
t("lista vuota: niente", C:Plan("orders").state ~= "empty", true)
entries[1] = nil
t("lista vuota", C:Plan("list").state, "empty")
entries[1] = { recipeKey = 424242, qty = 1 }
game.known[424242] = { "Alchemy" }
t("spell sconosciuto: niente", C:Plan("list").state, "nothing")
entries[1] = nil

print("\n== il primo pronto vince ==")
game.known[13446] = { "Alchemy" }
game.open = "Alchemy"
game.learned[17556] = true
game.craftable[17556] = 20
entries[1] = { recipeKey = 15997, qty = 4 }
plan = C:Plan(nil)
t("l'ordine vecchio", plan.target.orderKey, first.key)
t("i suoi due", plan.count, 2)

print("\n== il clic ==")
game.combat = true
local started, reason = C:CraftNext(nil)
t("in combattimento no", reason, "combat")
game.combat = false
game.casting = true
started, reason = C:CraftNext(nil)
t("mentre si lancia no", reason, "casting")
game.casting = false
started, reason, plan = C:CraftNext(nil)
t("parte", started, true)
t("CraftRecipe con lo spell", game.crafted[1] and game.crafted[1].spellID, 17556)
t("e quante volte", game.crafted[1] and game.crafted[1].count, 2)

print("\n== il conto dei craft lanciati da qui ==")
C:OnSpellSucceeded("UNIT_SPELLCAST_SUCCEEDED", "player", "guid", 17556)
t("al primo ordine", Store:Remaining(first, 13446), 1)
t("non al secondo", Store:Remaining(second, 13446), 5)
C:OnSpellSucceeded("UNIT_SPELLCAST_SUCCEEDED", "target", "guid", 17556)
t("un altro unit non conta", Store:Remaining(first, 13446), 1)
C:OnSpellSucceeded("UNIT_SPELLCAST_SUCCEEDED", "player", "guid", 17556)
t("finito il primo", Store:Remaining(first, 13446), 0)
t("sessione chiusa", C.session, nil)
C:OnSpellSucceeded("UNIT_SPELLCAST_SUCCEEDED", "player", "guid", 17556)
t("lanciato da Blizzard: all'ordine che aspetta", Store:Remaining(second, 13446), 4)

print("\n== un ordine arrivato dopo il primo craft ==")
C, game = freshCrafting()
C:OnSpellSucceeded("UNIT_SPELLCAST_SUCCEEDED", "player", "guid", 17556)
t("nessun ordine: niente", next(C:OrderSpells()), nil)
local late = receive("lt01", { { recipeKey = 13446, qty = 2 } })
C:OnOrdersChanged()                         -- il messaggio di OrderStore
C:OnSpellSucceeded("UNIT_SPELLCAST_SUCCEEDED", "player", "guid", 17556)
t("contato", Store:Remaining(late, 13446), 1)
C:OnSpellSucceeded("UNIT_SPELLCAST_SUCCEEDED", "player", "guid", 999)
t("uno spell qualunque non tocca niente", Store:Remaining(late, 13446), 1)

print("\n== la lista si scala solo dal bottone ==")
C, game = freshCrafting()
game.known[15997] = { "Engineering" }
game.open, game.learned[19800], game.craftable[19800] = "Engineering", true, 10
entries[1] = { recipeKey = 15997, qty = 2 }
C:OnSpellSucceeded("UNIT_SPELLCAST_SUCCEEDED", "player", "guid", 19800)
t("craft da Blizzard: la lista resta", entries[1] and entries[1].qty, 2)
C:CraftNext("list")
C:OnSpellSucceeded("UNIT_SPELLCAST_SUCCEEDED", "player", "guid", 19800)
t("dal bottone: scende", entries[1] and entries[1].qty, 1)
C:OnSpellSucceeded("UNIT_SPELLCAST_SUCCEEDED", "player", "guid", 19800)
t("a zero esce dalla lista", #entries, 0)

print("\n== interrotto ==")
entries[1] = { recipeKey = 15997, qty = 5 }
C:CraftNext("list")
C:OnSpellStopped("UNIT_SPELLCAST_INTERRUPTED", "player", "guid", 19800)
t("la sessione si chiude", C.session, nil)
C:OnSpellSucceeded("UNIT_SPELLCAST_SUCCEEDED", "player", "guid", 19800)
t("e il craft dopo non scala la lista", entries[1].qty, 5)
C:CraftNext("list")
C:OnTradeSkillClosed()
t("chiuso il mestiere: chiusa", C.session, nil)

print("\n== un incantamento: la mano per scegliere l'oggetto ==")
C, game = freshCrafting()
local enchant = receive("en01", { { recipeKey = -20015, qty = 1 } }, { mode = "trade" })
game.known[-20015] = { "Enchanting" }
game.open, game.learned[20015], game.craftable[20015] = "Enchanting", true, 1
started, reason = C:CraftNext(enchant.key)
t("parte cosi'", reason, "enchant")
t("e lanciato come fa Blizzard senza oggetto: la mano per sceglierlo", #game.crafted, 1)
t("una volta", game.crafted[1] and game.crafted[1].count, 1)
C:OnSpellStopped("UNIT_SPELLCAST_FAILED", "player", "guid", 20015)
t("un tentativo fallito non chiude", C.session ~= nil, true)
C:OnSpellSucceeded("UNIT_SPELLCAST_SUCCEEDED", "player", "guid", 20015)
t("lanciato sull'oggetto: contato", Store:Remaining(enchant, -20015), 0)

print("\n== un incantamento col rod: il bottone non si ferma, decide il lancio ==")
C, game = freshCrafting()
capi = C:GetApi()
game.timers, game.requirements = {}, { [20015] = { { name = "Runed Truesilver Rod", met = false, type = 1 } } }
capi.After = function(_, fn) game.timers[#game.timers + 1] = fn end
capi.Requirements = function(spellID) return game.requirements[spellID] end
capi.IsTargeting = function() return game.targeting == true end
local rodOrder = receive("en02", { { recipeKey = -20015, qty = 1 } }, { mode = "trade" })
game.known[-20015] = { "Enchanting" }
game.open, game.learned[20015], game.craftable[20015] = "Enchanting", true, 1
t("il rod non lo ferma", C:Plan(rodOrder.key).state, C.READY)
game.targeting = true
started, reason = C:CraftNext(rodOrder.key)
t("lanciato", reason, "enchant")
for _, fn in ipairs(game.timers) do fn() end
game.timers = {}
t("con la mano sullo schermo nessun allarme", C.refusal, nil)
game.targeting = false
C:CraftNext(rodOrder.key)
for _, fn in ipairs(game.timers) do fn() end
game.timers = {}
t("senza mano: lo dice, e nomina il rod", C.refusal and C.refusal.requires and C.refusal.requires[1], "Runed Truesilver Rod")
t("l'incantamento resta: lanciato dalla finestra conta ancora", C.session ~= nil, true)
C:OnTradeSkillClosed()
t("e nemmeno il mestiere che si chiude lo ferma (lo chiude il gioco, con la mano)", C.session ~= nil, true)
C:OnSpellSucceeded("UNIT_SPELLCAST_SUCCEEDED", "player", "guid", 20015)
t("lanciato dalla finestra: contato", Store:Remaining(rodOrder, -20015), 0)
C.refusal = nil

print("\n== a serie finita il mestiere si richiude, se l'ha aperto il gemello ==")
C, game = freshCrafting()
local capi = C:GetApi()
game.now, game.timers, game.closed = 100, {}, 0
capi.Now = function() return game.now end
capi.After = function(_, fn) game.timers[#game.timers + 1] = fn end
capi.CloseProfession = function() game.closed = game.closed + 1 end
local function runTimers()
  local due = game.timers
  game.timers = {}
  for _, fn in ipairs(due) do fn() end
end
local function craftOnce() C:OnSpellSucceeded("UNIT_SPELLCAST_SUCCEEDED", "player", "guid", 19800) end
game.known[15997] = { "Engineering" }
game.learned[19800], game.craftable[19800] = true, 10
entries[1] = { recipeKey = 15997, qty = 2 }
game.open = "Engineering"
C:OnTradeSkillShow()
C:CraftNext("list"); craftOnce(); craftOnce(); runTimers()
t("aperto a mano: resta aperto", game.closed, 0)
t("e niente da aspettare", #game.timers, 0)
C:OnTradeSkillClosed()
entries[1] = { recipeKey = 15997, qty = 2 }
C:NoteOpening("Engineering")
C:OnTradeSkillShow()
t("aperto dal gemello: segnato", C.openedHere, "Engineering")
C:CraftNext("list"); craftOnce()
runTimers()
t("a meta' serie niente: il controllo della partenza tace", game.closed, 0)
t("e la serie continua", C.session ~= nil, true)
craftOnce()
t("finita: si aspetta un attimo", game.closed, 0)
runTimers()
t("e poi si chiude", game.closed, 1)
t("una volta sola", C.openedHere, nil)
entries[1] = { recipeKey = 15997, qty = 1 }
entries[2] = { recipeKey = 15997, qty = 3, crafter = "Tizio Rossi" }
C:NoteOpening("Engineering")
C:OnTradeSkillShow()
C:CraftNext(entries[1]); craftOnce(); runTimers()
t("un'altra riga pronta nello stesso mestiere: resta aperto", game.closed, 1)
t("e resta segnato", C.openedHere, "Engineering")
C:CraftNext("list")
C:OnSpellStopped("UNIT_SPELLCAST_INTERRUPTED", "player", "guid", 19800)
runTimers()
t("interrotta: resta aperto", game.closed, 1)
game.casting = true
C:CloseIfDone()
t("mentre si lancia qualcosa no", game.closed, 1)
game.casting = false
game.open = "Alchemy"
C:OnTradeSkillShow()
t("un altro mestiere aperto a mano: il segno se ne va", C.openedHere, nil)
C:NoteOpening("Engineering")
game.now = game.now + 30
game.open = "Engineering"
C:OnTradeSkillShow()
t("un clic di mezzo minuto fa non vale", C.openedHere, nil)
C:NoteOpening("Engineering")
C:OnTradeSkillShow()
C:OnTradeSkillClosed()
t("chiuso a mano: il segno se ne va", C.openedHere, nil)

print("\n== Loom, Anvil: il gioco non crafta e non lo dice ==")
_G.RecipeRegistryOrdersDB = nil
C, game = freshCrafting()
capi = C:GetApi()
game.timers, game.requirements = {}, {}
capi.After = function(_, fn) game.timers[#game.timers + 1] = fn end
capi.Requirements = function(spellID) return game.requirements[spellID] end
local loomOrder = receive("lm01", { { recipeKey = 13446, qty = 1 } })
game.known[13446] = { "Alchemy" }
game.learned[17556], game.craftable[17556] = true, 3
game.open = "Alchemy"
game.requirements[17556] = { { name = "Loom", met = false } }
local plan = C:Plan(loomOrder.key)
t("lontano dal Loom: non e' pronto", plan.state, C.REQUIRES)
t("e dice cosa manca", plan.requires and plan.requires[1], "Loom")
started, reason = C:CraftNext(loomOrder.key)
t("il clic non lancia niente", #game.crafted, 0)
t("e dice perche'", reason, C.REQUIRES)
t("il nome resta per quando il mestiere e' chiuso", _G.RecipeRegistryOrdersDB.requirements[17556][1], "Loom")
game.requirements[17556][1].met = true
runTimers()
t("avvicinandosi al Loom il bottone se ne accorge", C.watch and C.watch[17556], "")
t("ora si'", C:Plan(loomOrder.key).state, C.READY)
local state = C:RequirementState(17556, "Alchemy")
t("col mestiere aperto: letti adesso", state and state.live, true)
t("e non manca niente", state and #state.unmet, 0)
C:OnTradeSkillClosed()
game.open = nil
state = C:RequirementState(17556, "Alchemy")
t("a mestiere chiuso: i nomi visti", state and state.names[1], "Loom")
t("ma non si sa se c'e'", state and state.live, false)
t("una ricetta senza requisiti: niente", C:RequirementState(15997, "Engineering"), nil)
runTimers()
t("chiuso il mestiere il controllo si ferma", #game.timers, 0)
game.open = "Alchemy"
game.requirements[17556] = {}
C:Plan(loomOrder.key)
t("requisito tolto dal gioco: dimenticato", _G.RecipeRegistryOrdersDB.requirements[17556], nil)
game.requirements[17556] = { { name = "Runed Truesilver Rod", met = false, type = 1 } }
t("un attrezzo (il rod) non ferma il bottone: decide il lancio", C:Plan(loomOrder.key).state, C.READY)
t("e non resta come requisito", _G.RecipeRegistryOrdersDB.requirements[17556], nil)
game.requirements[17556] = { { name = "Loom", met = false, type = 0 }, { name = "Runed Truesilver Rod", met = false, type = 1 } }
plan = C:Plan(loomOrder.key)
t("con un posto e un attrezzo conta il posto", plan.requires and table.concat(plan.requires, ","), "Loom")
game.requirements[17556] = {}
C:Plan(loomOrder.key)

print("\n== un craft lanciato che non parte ==")
local changes = {}
C.SendMessage = function(_, _, why) changes[#changes + 1] = why end
game.timers = {}
started = C:CraftNext(loomOrder.key)
t("lanciato", started, true)
runTimers()
t("niente e' partito: la sessione finisce", C.session, nil)
t("e lo si annuncia", changes[#changes], "no-cast")
t("con la ricetta", C.refusal and C.refusal.label ~= nil, true)
C:CraftNext(loomOrder.key)
C:OnSpellStart("UNIT_SPELLCAST_START", "player", "guid", 17556)
runTimers()
t("partito: resta", C.session ~= nil, true)
C:OnSpellStopped("UNIT_SPELLCAST_INTERRUPTED", "player", "guid", 17556)
C:CraftNext(loomOrder.key)
game.casting = true
runTimers()
t("si sta lanciando: resta", C.session ~= nil, true)
game.casting = false
C.SendMessage = nil

print("\n== una riga mia con un reagente da craftare: prima lui ==")
C, game = freshCrafting()
entries[1] = { recipeKey = 15997, qty = 2, crafter = "Tizio Rossi" }
Addon.ShoppingList.SelfParts = function(_, entry)
  if entry == entries[1] then return { { recipeKey = 13446, qty = 3, itemID = 13446 } } end
  return {}
end
local selfTargets = C:Targets("list")
t("prima il reagente", selfTargets[1] and selfTargets[1].recipeKey, 13446)
t("segnato come parte", selfTargets[1] and selfTargets[1].part, true)
t("poi la ricetta", selfTargets[2] and selfTargets[2].recipeKey, 15997)
t("anche dal bottone della riga", C:Targets(entries[1])[1].recipeKey, 13446)
game.known[13446] = { "Alchemy" }
game.known[15997] = { "Engineering" }
game.open, game.learned[17556], game.craftable[17556] = "Alchemy", true, 5
local selfPlan = C:Plan(entries[1])
t("il Craft della riga fa prima il reagente", selfPlan.target and selfPlan.target.recipeKey, 13446)
t("quanti ne mancano", selfPlan.count, 3)
C:CraftNext(entries[1])
C:OnSpellSucceeded("UNIT_SPELLCAST_SUCCEEDED", "player", "guid", 17556)
t("un reagente fatto non fa calare la riga", entries[1].qty, 2)
Addon.ShoppingList.SelfParts = nil
C:OnSpellStopped("UNIT_SPELLCAST_INTERRUPTED", "player", "guid", 17556)

print("\n== cosa si consegna ==")
C, game = freshCrafting()
local deliver = receive("dv01", { { recipeKey = 13446, qty = 3 }, { recipeKey = 15997, qty = 2 } })
local items = C:DeliveryItems(deliver)
t("le pozioni", items[13446], 3)
t("i proiettili: cinque a craft", items[15997], 10)
game.bags[13446], game.bags[15997] = 3, 4
ok, why, items = C:Deliver(deliver.key)
t("mancano pezzi", why, "missing")
t("quanti", items[15997], 6)
t("le pozioni ci sono", items[13446], nil)
game.bags[15997] = 10
t("ora si'", C:Deliver(deliver.key), true)
t("in coda", Store:JobsFor(deliver.key)[1].items[15997], 10)
local noItem = receive("dv02", { { recipeKey = -20015, qty = 1 } })
ok, why = C:Deliver(noItem.key)
t("un incantamento non ha oggetto", why, "no-item")

print("\n== un reagente fatto per l'ordine si crafta e non si consegna ==")
C, game = freshCrafting()
local withPart = receive("pt01", { { recipeKey = 15997, qty = 2, part = true }, { recipeKey = 13446, qty = 3 } })
t("la riga del reagente arriva segnata", withPart and withPart.lines[1].part, true)
t("l'altra no", withPart and withPart.lines[2].part, nil)
local partItems = C:DeliveryItems(withPart)
t("si consegnano le pozioni", partItems and partItems[13446], 3)
t("non il reagente", partItems and partItems[15997], nil)
local partTargets = C:Targets(withPart.key)
t("il reagente si crafta per primo", partTargets[1] and partTargets[1].recipeKey, 15997)
t("poi le pozioni", partTargets[2] and partTargets[2].recipeKey, 13446)

print("\n== rifiutare: prima di craftare, con i materiali in borsa ==")
C, game = freshCrafting()
local refusing = receive("rf01", { { recipeKey = 13446, qty = 2 } })
t("niente arrivato: si puo'", C:CanRefuse(refusing), true)
Store:RecordMail({ sender = "Caio Bianchi", attachments = { [13467] = 4 },
  marker = Codec.Decode(Codec.Encode({ orderId = "rf01", kind = "mat", lines = { { recipeKey = 13446, qty = 2 } },
    batch = 1, of = 1, items = { [13467] = 4 } })) })
t("arrivati i materiali", refusing.arrived[13467], 4)
local can, whyNot, missing = C:CanRefuse(refusing)
t("ancora in cassetta: no", whyNot, "in-mailbox")
t("e dice cosa manca", missing and missing[13467], 4)
game.bags[13467] = 4
t("presi dalla cassetta: si'", C:CanRefuse(refusing), true)
Store:RecordCraft(refusing.key, 13446, 1)
can, whyNot = C:CanRefuse(refusing)
t("dopo un craft: no", whyNot, "crafted")
ok, why = Store:Refuse(refusing.key)
t("e neanche dall'archivio", why, "crafted")
t("lo stato non cambia", refusing.status, "crafting")

print("\n== il risultato gia' in borsa ==")
local stocked = receive("rb01", { { recipeKey = 13446, qty = 2 } })
t("borse vuote: no", C:ResultInBags(stocked), false)
game.bags[13446] = 2
t("le pozioni ci sono: si'", C:ResultInBags(stocked), true)
t("un incantamento non si guarda in borsa", C:ResultInBags(receive("rb02", { { recipeKey = -20015, qty = 1 } })), false)

print("\n== il mestiere si richiude anche dopo i craft fatti dalla finestra ==")
C, game = freshCrafting()
capi = C:GetApi()
game.now, game.timers, game.closed = 100, {}, 0
capi.Now = function() return game.now end
capi.After = function(_, fn) game.timers[#game.timers + 1] = fn end
capi.CloseProfession = function() game.closed = game.closed + 1 end
local function blizzardCraft() C:OnSpellSucceeded("UNIT_SPELLCAST_SUCCEEDED", "player", "guid", 17556) end
local byWindow = receive("bw01", { { recipeKey = 13446, qty = 2 } })
game.known[13446] = { "Alchemy" }
game.learned[17556], game.craftable[17556] = true, 5
game.open = "Alchemy"
C:OnTradeSkillShow()
blizzardCraft(); blizzardCraft()
t("contati all'ordine", Store:Remaining(byWindow, 13446), 0)
runTimers()
t("aperto a mano: resta aperto", game.closed, 0)
t("e lo dice", C.closeNote and C.closeNote.result, "not opened by the addon")
C:OnTradeSkillClosed()
local again = receive("bw02", { { recipeKey = 13446, qty = 2 } })
game.open = nil
C:NoteOpening("Alchemy")
game.open = "Alchemy"
C:OnTradeSkillShow()
blizzardCraft()
runTimers()
t("a meta' no: c'e' ancora da fare", game.closed, 0)
t("e lo dice", C.closeNote and C.closeNote.result, "something else is ready")
blizzardCraft()
runTimers()
t("finito dalla finestra: si chiude", game.closed, 1)
t("e lo dice", C.closeNote and C.closeNote.result, "closed")
t("l'ordine e' fatto", Store:Remaining(again, 13446), 0)

print("\n== il promemoria: cosa resta da fare ==")
C, game = freshCrafting()
local p1 = receive("pw01", { { recipeKey = 13446, qty = 2 } })
t("solo la richiesta: da craftare", Store:PendingKind(p1), "craft")
Store:RecordMail({ sender = "Sempronio", attachments = { [13467] = 2 },
  marker = Codec.Decode(Codec.Encode({ orderId = "pw02", kind = "mat", lines = { { recipeKey = 13446, qty = 1 } },
    batch = 1, of = 2, items = { [13467] = 2 } })) })
local p2 = Store:GetOrder("in:Sempronio:pw02")
t("una busta di due: aspetta i materiali", Store:PendingKind(p2), "materials")
Store:RecordCraft(p1.key, 13446, 2)
t("tutto fatto: da consegnare", Store:PendingKind(p1), "deliver")
Store:Deliver(p1.key, { [13446] = 2 })
t("in coda: aspetta Send", Store:PendingKind(p1), "send")
local work = Store:PendingWork()
t("due miei", work.mine, 2)
t("uno aspetta Send", work.kinds.send, 1)
t("uno i materiali", work.kinds.materials, 1)
t("chi li ha chiesti, in ordine", work.requesters[1] .. "," .. work.requesters[2], "Caio Bianchi,Sempronio")
local onAlt = receive("pw03", { { recipeKey = 13446, qty = 1 } })
onAlt.crafter = "Rhazelyn Davian"
work = Store:PendingWork()
t("quello di un altro mio personaggio sta a parte", work.others[1] and work.others[1].crafter, "Rhazelyn Davian")
t("e non fra i miei", work.mine, 2)
Store:MarkSent(Store:JobsFor(p1.key)[1])
t("spedito: chiuso, niente da fare", Store:PendingKind(p1), nil)
t("ne resta uno mio", Store:PendingWork().mine, 1)

print("\n== il gemello segna anche se il mestiere si apre durante il clic ==")
C, game = freshCrafting()
capi = C:GetApi()
game.now = 100
capi.Now = function() return game.now end
game.open = "Alchemy"
C:OnTradeSkillShow()
t("aperto prima del segno: ancora niente", C.openedHere, nil)
C:NoteOpening("Alchemy")
t("il segno subito dopo vale", C.openedHere, "Alchemy")
C:OnTradeSkillClosed()
C:OnTradeSkillShow()
game.now = game.now + 5
C:NoteOpening("Alchemy")
t("un segno di cinque secondi dopo no", C.openedHere, nil)

-- ------------------------------------------------------------ consegna in parte

-- L'artigiano non riesce a finire (un vincolato, un materiale suo): parte cio'
-- che e' fatto, con i materiali arrivati e non usati (l'utente, 27/12).
print("\n== consegna in parte ==")
RECIPES[777] = { label = "Bolt", spellID = 7770, createdItemID = 777, numCreated = 1, professionName = "Tailoring" }
RECIPES[888] = { label = "Bag", spellID = 8880, createdItemID = 888, numCreated = 1, professionName = "Tailoring" }
local REAGENTS = {
  [13446] = { { itemID = 13464, count = 2 }, { itemID = 13465, count = 1 }, { itemID = 8925, count = 1 } },
  [777] = { { itemID = 666, count = 4 } },
  [888] = { { itemID = 777, count = 2 }, { itemID = 555, count = 1 } },
}
C, game = freshCrafting()
Addon.ShoppingList.ResolveRecipe = function(_, entry)
  local reagents = REAGENTS[entry.recipeKey]
  return reagents and { reagents = reagents } or nil
end
dofile("Orders/MailCompose.lua")
local Compose = Addon.OrdersMailCompose

-- tre pozioni ordinate, una fatta; le fiale le metteva l'artigiano e non le ha
local half = receive("hp01", { { recipeKey = 13446, qty = 3 } }, { crafterSupplies = { [8925] = true } })
half.arrived = { [13464] = 6, [13465] = 3 }
local plan, reason = C:PartialDelivery(half)
t("niente craft: niente consegna in parte", reason, "nothing-crafted")
Store:RecordCraft(half.key, 13446, 1)
game.bags = { [13446] = 1, [13464] = 4, [13465] = 7, [8925] = 0 }
plan = C:PartialDelivery(half)
t("la pozione fatta", plan.pieces[13446], 1)
t("tornano i Sansam non usati", plan.back[13464], 4)
t("e la Silversage arrivata, non la mia in piu'", plan.back[13465], 2)
t("le fiale sono dell'artigiano: non tornano", plan.back[8925], nil)
t("niente che manca", next(plan.short), nil)
t("i craft per riga", plan.done[1], 1)
game.bags[13464] = 2
plan = C:PartialDelivery(half)
t("in borsa ce ne sono meno: parte quello che c'e'", plan.back[13464], 2)
t("e il resto lo dice", plan.short[13464], 2)
game.bags[13464] = 4
game.bags[13446] = 0
plan, reason = C:PartialDelivery(half)
t("la pozione fatta non e' in borsa: no", reason, "missing")
game.bags[13446] = 1

local ok2 = C:DeliverPartial(half.key)
t("in coda", ok2, true)
local job = Store:JobsFor(half.key)[1]
t("la busta porta pezzi e avanzi", job.items[13446] == 1 and job.items[13464] == 4 and job.items[13465] == 2, true)
t("e i craft fatti", job.done and job.done[1], 1)
t("l'ordine lo sa", half.partial and half.partial[1], 1)
t("non si mette in coda due volte", select(2, C:DeliverPartial(half.key)), "queued")
local _, body = Compose.Build(half, job, 1, 1, job.items, { recipe = function() return "Major Healing Potion" end,
  item = function(id) return "item " .. id end })
t("il testo dice quanto e' fatto", body:find("could craft of your order: 1 of 3 Major Healing Potion.", 1, true) ~= nil, true)
t("e che tornano i materiali", body:find("materials I didn't use come back", 1, true) ~= nil, true)
t("il marcatore porta i craft fatti", Codec.Decode(body).done[1], 1)
Store:Load()
t("dopo un /reload il lavoro li ha ancora", Store:JobsFor(half.key)[1].done[1], 1)
t("e l'ordine pure", Store:GetOrder(half.key).partial[1], 1)

-- un reagente fatto per l'ordine: i bolt in piu' tornano anche loro
local bags = receive("bg01", { { recipeKey = 777, qty = 4, part = true }, { recipeKey = 888, qty = 2 } },
  { crafterSupplies = { [555] = true } })
bags.arrived = { [666] = 16 }
Store:RecordCraft(bags.key, 777, 3)
Store:RecordCraft(bags.key, 888, 1)
game.bags = { [888] = 1, [777] = 1, [666] = 4, [555] = 0 }
plan = C:PartialDelivery(bags)
t("una borsa fatta", plan.pieces[888], 1)
t("il bolt fatto e non usato torna", plan.back[777], 1)
t("e la Runecloth avanzata", plan.back[666], 4)
t("i craft per riga, la part prima", plan.done[1] .. "," .. plan.done[2], "3,1")

-- ------------------------------------------------------------ di chi sono i materiali

-- La prova del 27/12: le fiale del Blackmouth Oil le mette l'artigiano, la
-- fiala della Minor Mana Potion la manda il committente. In borsa ce n'e' una,
-- quella arrivata: il gioco diceva Craft 1 sull'olio, e la pozione restava
-- ferma senza materiali e senza un perche'.
print("\n== i materiali arrivati sono del loro ordine ==")
RECIPES[6370] = { label = "Blackmouth Oil", spellID = 7836, createdItemID = 6370, numCreated = 1,
  professionName = "Alchemy" }
RECIPES[2455] = { label = "Minor Mana Potion", spellID = 2331, createdItemID = 2455, numCreated = 1,
  professionName = "Alchemy" }
REAGENTS[6370] = { { itemID = 6358, count = 2 }, { itemID = 3371, count = 1 } }
REAGENTS[2455] = { { itemID = 785, count = 1 }, { itemID = 2447, count = 1 }, { itemID = 3371, count = 1 } }
C, game = freshCrafting()
Addon.ShoppingList.ResolveRecipe = function(_, entry)
  local reagents = REAGENTS[entry.recipeKey]
  return reagents and { reagents = reagents } or nil
end
local oil = receive("bo01", { { recipeKey = 6370, qty = 2 } }, { crafterSupplies = { [3371] = true } })
oil.arrived = { [6358] = 4 }
Store:SetStatus(oil, "materials", "All materials arrived")
local potion = receive("mp01", { { recipeKey = 2455, qty = 1 } })
potion.arrived = { [785] = 1, [2447] = 1, [3371] = 1 }
Store:SetStatus(potion, "materials", "All materials arrived")
game.bags = { [6358] = 4, [3371] = 1, [785] = 1, [2447] = 1 }
local reserved = C:Reserved()
t("la fiala e' della pozione", reserved[potion.key] and reserved[potion.key][3371], 1)
t("l'olio tiene i suoi Oily Blackmouth", reserved[oil.key] and reserved[oil.key][6358], 4)
t("e nessuna fiala: la mette l'artigiano", reserved[oil.key][3371], nil)
t("per l'olio, fiale libere: nessuna", C:FreeCount(3371, oil.key), 0)
t("per la pozione, la sua", C:FreeCount(3371, potion.key), 1)
local state = C:SupplyState(oil)
t("l'olio vuole 2 fiale dell'artigiano", state.supplies and state.supplies[3371], 2)
t("e le deve trovare tutte e due", state.short and state.short[3371], 2)
t("niente sparito", state.missing, nil)
t("la pozione non chiede niente all'artigiano", C:SupplyState(potion).supplies, nil)

game.open = "Alchemy"
game.learned[7836], game.learned[2331] = true, true
game.known[6370], game.known[2455] = { "Alchemy" }, { "Alchemy" }
game.craftable[7836], game.craftable[2331] = 1, 1
local oilPlan = C:Plan(oil.key)
t("il gioco direbbe 1, ma la fiala non e' dell'olio", oilPlan.state, C.MATERIALS)
t("e il piano dice quale", oilPlan.held, 3371)
local potionPlan = C:Plan(potion.key)
t("la pozione si fa", potionPlan.state, C.READY)
t("una volta", potionPlan.count, 1)
t("Craft next sceglie la pozione, non l'olio", C:Plan("orders").target.orderKey, potion.key)

-- l'olio fatto lo stesso, dalla finestra di Blizzard: la fiala non c'e' piu'
Store:RecordCraft(oil.key, 6370, 1)
game.bags = { [6358] = 2, [3371] = 0, [785] = 1, [2447] = 1, [6370] = 1 }
state = C:SupplyState(potion)
t("la pozione lo dice: la sua fiala non e' in borsa", state.missing and state.missing[3371], 1)
t("per l'olio ne manca una sola, ora", C:SupplyState(oil).short[3371], 1)
t("l'olio tiene solo gli Oily Blackmouth che gli servono", C:Reserved()[oil.key][6358], 2)
game.bags[3371] = 3
t("ricomprate: la pozione e' a posto", C:SupplyState(potion).missing, nil)
t("e l'olio ha la sua", C:SupplyState(oil).short, nil)
game.craftable[7836] = 3
t("l'olio ne fa una, quella che manca", C:Plan(oil.key).count, 1)

-- il marcatore: s= solo su una consegna, e lungo quanto le righe
local lines2 = { { recipeKey = 13446, qty = 3 }, { recipeKey = 15997, qty = 2 } }
t("craft per riga sbagliati: no", select(2, Codec.Encode({ orderId = "ab12", kind = "dlv", lines = lines2,
  done = { 1 } })), "invalid-done")
local dlv = Codec.Decode(Codec.Encode({ orderId = "ab12", kind = "dlv", lines = lines2, done = { 1, 0 } }))
t("una consegna in parte si rilegge", dlv.done[1] .. "," .. dlv.done[2], "1,0")
t("una consegna intera non ne ha", Codec.Decode(Codec.Encode({ orderId = "ab12", kind = "dlv", lines = lines2 })).done, nil)
t("una richiesta lo ignora", Codec.Decode(Codec.Encode({ orderId = "ab12", kind = "req", lines = lines2,
  done = { 1, 0 } })).done, nil)

-- chi ha ordinato: l'ordine si chiude consegnato in parte
Addon, entries = freshAddon()
Store, Codec = Addon.OrderStore, Addon.OrdersMailCodec
local mine = Store:CreateOutgoing({ crafter = "Caio Bianchi", lines = { { recipeKey = 13446, qty = 3 } },
  materials = { [13464] = 6 } })
Store:SetStatus(mine, "sent", "Sent")
local marker = Codec.Decode(Codec.Encode({ orderId = mine.id, kind = "dlv", lines = mine.lines, batch = 1, of = 1,
  items = { [13446] = 1, [13464] = 4 }, done = { 1 } }))
Store:RecordMail({ sender = "Caio Bianchi", marker = marker, attachments = { [13446] = 1, [13464] = 4 } })
mine = Store:GetOrder(mine.key)
t("dall'altra parte: consegnato", mine.closedFrom or mine.status, "delivered")
t("in parte", mine.partial and mine.partial[1], 1)

print(fails == 0 and "\nTUTTO OK" or ("\nFALLITI: " .. fails))
os.exit(fails == 0 and 0 or 1)
