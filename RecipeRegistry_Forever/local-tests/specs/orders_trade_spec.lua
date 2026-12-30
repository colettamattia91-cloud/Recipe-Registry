-- Lo scambio che si riempie da solo con i materiali di un ordine chiesto con
-- Ask (Orders/TradeFill.lua), e la striscia che lo dice (UI/TradeBar.lua).
--
-- Il gioco e' finto ma sta dove sta quello vero: borse con le pile, il cursore,
-- la finestra di scambio, gli eventi che arrivano dopo. Cosi' si provano anche
-- le chiamate al gioco, non solo il conto.

local fails = 0
local function t(label, got, want)
  local ok = (got == want)
  if not ok then fails = fails + 1 end
  print(string.format("%-4s %-64s %s", ok and "ok" or "FAIL", label, tostring(got)))
end

-- ------------------------------------------------------------ il tempo

local clock, timers = 1000000, {}
_G.time = function() return math.floor(clock) end
local function after(delay, fn)
  local timer = { at = clock + delay, fn = fn, n = #timers }
  timers[#timers + 1] = timer
  return timer
end
local function run(seconds)
  local stop = clock + seconds
  while true do
    local index
    for i, timer in ipairs(timers) do
      if timer.at <= stop and (not index or timer.at < timers[index].at) then index = i end
    end
    if not index then break end
    local timer = table.remove(timers, index)
    clock = math.max(clock, timer.at)
    if not timer.cancelled then timer.fn() end
  end
  clock = stop
end

-- ------------------------------------------------------------ il gioco

local CRUSADER, AGILITY, BOUND_ENCHANT = -20034, -23800, -777
local ELIXIR, RING = 13445, 21755           -- cinque in una pila, e uno per posto
local SHARD, ORB, DUST, BOUND = 14344, 12811, 16204, 99001
local STAMINA, MINOR, FISHING = -7420, -7863, -13620       -- petto, stivali, guanti
local ROBE, BOOTS, GLOVES, SWORD, STAFF = 5001, 5002, 5003, 5004, 5005
local KINDS = { [ROBE] = "INVTYPE_ROBE", [BOOTS] = "INVTYPE_FEET", [GLOVES] = "INVTYPE_HAND",
  [SWORD] = "INVTYPE_WEAPON", [STAFF] = "INVTYPE_2HWEAPON" }
local NAMES = { [ROBE] = "Brown Robe", [BOOTS] = "Old Boots", [GLOVES] = "Old Gloves", [SWORD] = "Old Sword", [SHARD] = "Large Brilliant Shard", [ORB] = "Righteous Orb", [DUST] = "Illusion Dust",
  [ELIXIR] = "Elixir of Superior Defense", [RING] = "Gem Studded Band" }
local RECIPES = {
  [CRUSADER] = { label = "Enchant Weapon - Crusader", spellID = 20034, directEnchant = true,
    reagents = { { itemID = SHARD, count = 4 }, { itemID = ORB, count = 2 } } },
  [AGILITY] = { label = "Enchant Weapon - Agility", spellID = 23800, directEnchant = true,
    reagents = { { itemID = SHARD, count = 6 }, { itemID = DUST, count = 10 } } },
  [STAMINA] = { label = "Enchant Chest - Inferior Stamina", spellID = 7420, directEnchant = true,
    reagents = { { itemID = DUST, count = 1 } } },
  [MINOR] = { label = "Enchant Boots - Minor Stamina", spellID = 7863, directEnchant = true,
    reagents = { { itemID = DUST, count = 2 } } },
  [FISHING] = { label = "Enchant Gloves - Fishing", spellID = 13620, directEnchant = true,
    reagents = { { itemID = DUST, count = 3 } } },
  [ELIXIR] = { label = "Elixir of Superior Defense", spellID = 17554, createdItemID = ELIXIR,
    reagents = { { itemID = DUST, count = 1 } } },
  [RING] = { label = "Gem Studded Band", spellID = 25280, createdItemID = RING,
    reagents = { { itemID = DUST, count = 1 } } },
}

local bag, cursor, window, partner, handlers, stubborn, theirEnchant
local worn, myEnchant = {}, nil          -- quello che indosso, e l'incantamento in sospeso sul mio pezzo
local BAG_SIZE = 24
local function fire(event, ...)
  for _, fn in ipairs(handlers[event] or {}) do fn(event, ...) end
end
local function counts(itemID)
  local n = 0
  for _, stack in pairs(bag) do if stack.itemID == itemID then n = n + stack.count end end
  return n
end
_G.C_Item = { GetItemCount = counts, GetItemInfoInstant = function(id) return id, nil, nil, KINDS[id] end }
_G.GetInventoryItemID = function(_, slot) return worn[slot] end
_G.PickupInventoryItem = function(slot) if worn[slot] then cursor = { stack = { itemID = worn[slot], count = 1 } } end end
_G.GetItemInfo = function(id) return NAMES[id] or ("item" .. id), nil, 1, nil, nil, nil, nil, nil, nil, nil, nil, nil, nil,
  id == BOUND and 1 or 0 end
_G.C_Container = {
  GetContainerNumSlots = function(b) return b == 0 and BAG_SIZE or 0 end,
  GetContainerNumFreeSlots = function() return 0, 0 end,
  GetContainerItemInfo = function(b, slot)
    local stack = b == 0 and bag[slot]
    return stack and { itemID = stack.itemID, stackCount = stack.count, isLocked = stack.locked == true,
      isBound = stack.itemID == BOUND } or nil
  end,
  SplitContainerItem = function(_, slot, count) cursor = { from = bag[slot], count = count } end,
  PickupContainerItem = function(_, slot)
    if cursor and cursor.count and not bag[slot] then
      cursor.from.count = cursor.from.count - cursor.count
      local stack = { itemID = cursor.from.itemID, count = cursor.count, locked = true }
      bag[slot] = stack
      cursor = nil
      after(0.2, function() stack.locked = nil end)
    elseif not cursor and bag[slot] and not bag[slot].locked then
      cursor = { stack = bag[slot] }
    end
  end,
}
_G.CursorHasItem = function() return cursor ~= nil end
_G.ClearCursor = function() cursor = nil end
_G.ClickTradeButton = function(slot)
  assert(slot >= 1 and slot <= 7, "un posto che non c'e'")
  assert(slot < 7 or (cursor and cursor.stack and KINDS[cursor.stack.itemID]), "nel settimo solo un pezzo da incantare")
  assert(window and not window[slot], "posto occupato")
  if stubborn or not (cursor and cursor.stack) then return end
  local stack = cursor.stack
  stack.locked, cursor = true, nil
  after(0.15, function()
    if not window then return end
    window[slot] = stack
    fire("TRADE_PLAYER_ITEM_CHANGED", slot)
  end)
end
_G.GetTradePlayerItemInfo = function(slot)
  local stack = window and window[slot]
  if not stack then return nil, nil, 0, nil, nil, nil, nil, 0 end
  return NAMES[stack.itemID], 1, stack.count, 1, slot == 7 and myEnchant or nil, false, false, stack.itemID
end
_G.GetTradeTargetItemInfo = function() return "Spada", 1, 1, 1, true, theirEnchant, 1 end
_G.UnitNameUnmodified = function(unit)
  if unit ~= "NPC" or not partner then return nil end
  return partner:match("^(%S+) (%S+)$")
end
_G.hooksecurefunc = function(name, hook)
  local original = _G[name]
  _G[name] = function(...) original(...) hook(...) end
end
_G.ERR_TRADE_COMPLETE, _G.ERR_TRADE_CANCELLED = "Trade complete.", "Trade cancelled."

local function openTrade(with)
  partner, window = with, {}
  fire("TRADE_SHOW")
end
local function stacks()
  local out = {}
  for slot = 1, 6 do out[#out + 1] = window[slot] and tostring(window[slot].count) or "-" end
  return table.concat(out, " ")
end
local function closeTrade()
  for _, stack in pairs(window or {}) do stack.locked = nil end
  window = nil
  fire("TRADE_CLOSED"); fire("TRADE_CLOSED")
end
-- how: "message" il messaggio dopo la chiusura, "early" prima, "silent" mai.
local function complete(how)
  _G.AcceptTrade()
  if how ~= "silent" then fire("TRADE_ACCEPT_UPDATE", 1, 0) end
  for slot, stack in pairs(bag) do
    for _, given in pairs(window) do if given == stack then bag[slot] = nil end end
  end
  if how == "early" then fire("UI_INFO_MESSAGE", 1, _G.ERR_TRADE_COMPLETE) end
  window = nil
  fire("TRADE_CLOSED"); fire("TRADE_CLOSED")
  if how == "message" then fire("UI_INFO_MESSAGE", 1, _G.ERR_TRADE_COMPLETE) end
  run(6)
end
local function cancelTrade()
  _G.AcceptTrade()
  fire("TRADE_ACCEPT_UPDATE", 1, 0)
  closeTrade()
  fire("UI_INFO_MESSAGE", 1, _G.ERR_TRADE_CANCELLED)
  run(6)
end
local function fill(...)
  bag = {}
  for i, stack in ipairs({ ... }) do bag[i] = { itemID = stack[1], count = stack[2] } end
end

-- ------------------------------------------------------------ frame finti, per la striscia

local Widget = {}
local function widget() return setmetatable({ _shown = true, _scripts = {} }, Widget) end
local methods = {
  SetText = function(self, text) self._text = tostring(text or "") end, GetText = function(self) return self._text end,
  Show = function(self) self._shown = true end, Hide = function(self) self._shown = false end,
  IsShown = function(self) return self._shown end, SetScript = function(self, n, fn) self._scripts[n] = fn end,
  CreateFontString = widget, CreateTexture = widget, GetHighlightTexture = widget,
  GetStringHeight = function() return 12 end, GetWidth = function() return 336 end,
}
Widget.__index = function(_, key)
  return methods[key] or (type(key) == "string" and key:find("^%u%l") and function() end) or nil
end
_G.CreateFrame, _G.TradeFrame, _G.UIParent = widget, widget(), widget()

-- ------------------------------------------------------------ due giocatori

local wire, players, printed
local function player(name, main)
  local mine = {}
  local function module()
    return {
      RegisterEvent = function(self, event, method)
        if not main then return end
        handlers[event] = handlers[event] or {}
        table.insert(handlers[event], function(...) self[method](self, ...) end)
      end,
      RegisterMessage = function(self, message, method)
        mine[message] = mine[message] or {}
        table.insert(mine[message], function(...) self[method](self, message, ...) end)
      end,
      SendMessage = function(_, message, ...) for _, fn in ipairs(mine[message] or {}) do fn(...) end end,
      ScheduleTimer = function(_, fn, delay) return after(delay or 0, fn) end,
      CancelTimer = function(_, timer) if timer then timer.cancelled = true end end,
    }
  end
  _G.RecipeRegistry = {
    NewModule = module, Print = function(_, text) printed[#printed + 1] = text end,
    Data = {
      GetPlayerKey = function() return name end, GetMemberKeyName = function(_, key) return key end,
      GetRecipeDisplayInfo = function(_, key)
        local r = RECIPES[key]
        return r and { recipeKey = key, label = r.label, spellID = r.spellID, directEnchant = r.directEnchant,
          createdItemID = r.createdItemID, reagents = r.reagents }
      end,
      EnsureRecipeReagents = function(_, info) return info end,
    },
    db = { profile = { orders = {} } },
  }
  _G.RecipeRegistryOrdersDB = nil
  for _, file in ipairs({ "Core/Compat.lua", "Data/Metadata/EnchantSlots.lua", "Orders/ShoppingPlanner.lua", "Orders/ShoppingList.lua",
    "Orders/MailCodec.lua", "Orders/OrderStates.lua", "Orders/MailPlan.lua", "Orders/OrderStore.lua",
    "Orders/OrderAsk.lua", "Orders/MailCompose.lua", "Orders/MailSend.lua", "Orders/TradeFill.lua",
    "Orders/Crafting.lua", "UI/Style.lua", "UI/TradeBar.lua" }) do dofile(file) end
  local A = _G.RecipeRegistry
  A.ShoppingList:OnInitialize(); A.OrderStore:OnInitialize(); A.MailSend:OnInitialize()
  A.OrderAsk:SetApi({
    PlayerKey = function() return name end, MemberKey = function(n) return n end,
    Online = function() return true end, InGuild = function() return true end,
    Send = function(to, payload) wire[#wire + 1] = { from = name, to = to, payload = payload } return true end,
    Chat = function() end, RecipeLink = function(key) return RECIPES[key].label end,
  })
  if main then A.TradeFill:OnEnable(); A.TradeBar:OnEnable(); A.Crafting:OnEnable() end
  players[name] = A
  return A
end
local function deliver()
  while #wire > 0 do
    local message = table.remove(wire, 1)
    players[message.to].OrderAsk:Receive(message.from, message.payload)
  end
end

local caio, tizio, order, inc, me
-- rows: { ricetta, quanti }; accepted: Tizio ha gia' detto di si'. crafter: i
-- miei occhi sono quelli di Tizio, che crafta, e non quelli di Caio.
local function begin(rows, accepted, crafter)
  handlers, wire, players, printed, timers = {}, {}, {}, {}, {}
  cursor, window, partner, stubborn, theirEnchant, myEnchant = nil, nil, nil, nil, nil, nil
  _G.AcceptTrade = function() end
  tizio = player("Tizio Rossi", crafter)
  caio = player("Caio Bianchi", not crafter)
  me = crafter and tizio or caio
  for _, row in ipairs(rows) do caio.ShoppingList:OrderFrom(row[1], "Enchanting", "Tizio Rossi", row[2]) end
  order = caio.OrderAsk:Ask("Tizio Rossi")[1]
  deliver()
  inc = tizio.OrderStore:List("in")[1]
  if accepted ~= false then tizio.OrderAsk:Answer(inc.key, true); deliver() end
end
local function plain(text) return (tostring(text):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
local function bar()
  local f = me.TradeBar.frame
  return f and f._shown and plain(f.text._text) or nil
end
local function button()
  local b = me.TradeBar.frame.button
  return b._shown and b._text or nil
end
local function need(itemID) return (caio.ShoppingList:GetItemNeed(itemID)) end

-- ------------------------------------------------------------ uno scambio solo

print("== uno scambio basta ==")
fill({ SHARD, 20 }, { ORB, 4 })
begin({ { CRUSADER, 2 } })
openTrade("Tizio Rossi"); run(3)
t("8 shard divise da una pila di 20, e le 4 orb", stacks(), "4 8 - - - -")
t("la striscia dice che c'e' tutto", bar(), "All the materials are in. Check them, then click Trade.")
t("niente da cliccare", button(), nil)
t("non ha accettato da solo", order.status, "accepted")
complete("message"); deliver()
t("andato: i materiali sono dati", order.status, "sent")
t("le righe sono uscite dalla lista", #caio.ShoppingList:GetEntries(), 0)
t("in borsa resta il resto della pila", counts(SHARD), 12)
t("Tizio lo sa", inc.status, "materials")
t("e sa quanto ha in mano", inc.arrived[SHARD], 8)
t("la chat lo dice", plain(printed[#printed]),
  "Tizio Rossi has all the materials. The order stays in your list until it's done.")
t("una volta sola", #printed, 1)

-- ------------------------------------------------------------ piu' scambi

print("\n== sei pile alla volta ==")
begin({ { AGILITY, 5 } })
fill({ SHARD, 10 }, { SHARD, 10 }, { SHARD, 10 }, { DUST, 20 }, { DUST, 20 }, { DUST, 5 }, { DUST, 5 })
t("servono 30 shard", need(SHARD), 30)
openTrade("Tizio Rossi"); run(3)
t("sei pile nella finestra", stacks(), "10 10 10 20 20 5")
t("la striscia dice cosa resta per dopo", bar(), "The window is full. For the next trade: 5 Illusion Dust.")
complete("silent"); deliver()
t("senza messaggio lo dicono le borse: dati in parte", order.status .. " " .. tostring(order.given[SHARD]), "accepted 30")
t("la lista non li richiede", need(SHARD), nil)
t("e chiede solo il resto", need(DUST), 5)
t("la riga e' pronta per il resto", caio.ShoppingList:RowStates()[1].ready, true)
t("Tizio ha una parte", inc.status .. " " .. tostring(inc.arrived[SHARD]) .. " " .. tostring(inc.arrived[DUST]),
  "received 30 45")
t("e non puo' piu' dire solo di no: ha i miei materiali", tizio.OrderAsk:CanDecline(inc), false)
t("la chat dice di scambiare ancora", plain(printed[#printed]),
  "Tizio Rossi still needs 5 Illusion Dust. Trade again and the rest goes in by itself.")
openTrade("Tizio Rossi"); run(3)
t("il secondo scambio mette il resto", stacks(), "5 - - - - -")
complete("early"); deliver()
t("e chiude i conti", order.status, "sent")
t("anche da Tizio", inc.status .. " " .. tostring(inc.arrived[DUST]), "materials 50")
openTrade("Tizio Rossi"); run(3)
t("lo scambio dell'incantamento resta vuoto", stacks(), "- - - - - -")
t("e la striscia dice cosa metterci", bar(), "Put the item for Enchant Weapon - Agility in the bottom slot.")

print("\n== comincia a incantare con una parte sola ==")
begin({ { AGILITY, 5 } })
fill({ SHARD, 10 }, { SHARD, 10 }, { SHARD, 10 }, { DUST, 20 }, { DUST, 20 }, { DUST, 5 }, { DUST, 5 })
openTrade("Tizio Rossi"); run(3)
complete("message"); deliver()
tizio.OrderStore:RecordCraft(inc.key, AGILITY, 1); deliver()
t("lui ha cominciato, il resto e' ancora da dare", inc.status .. "/" .. order.status, "crafting/accepted")
t("la riga resta in lista e chiede il resto", #caio.ShoppingList:GetEntries() .. " " .. tostring(need(DUST)), "1 5")
openTrade("Tizio Rossi"); run(3)
t("e lo scambio dopo lo mette", stacks(), "5 - - - - -")
complete("message"); deliver()
t("dato tutto", order.status .. " " .. tostring(inc.arrived[DUST]), "sent 50")
tizio.OrderStore:RecordCraft(inc.key, AGILITY, 4)
tizio.OrderStore:HandOver(inc.key); deliver()
t("e alla fine si chiude dai due lati", inc.status .. "/" .. order.status, "closed/closed")

print("\n== due righe si dividono quello che e' dato ==")
fill({ SHARD, 8 }, { SHARD, 6 }, { ORB, 4 }, { DUST, 10 })
begin({ { CRUSADER, 2 }, { AGILITY, 1 } })
caio.OrderAsk:AddGiven(order, { [SHARD] = 10 }); deliver()
t("dati 10 shard su 14", need(SHARD), 4)
local rows = caio.ShoppingList:RowStates()
t("la prima riga non ne vuole piu'", rows[1].plan.send[SHARD], nil)
t("la seconda ne vuole 4", rows[2].plan.send[SHARD], 4)
t("per posta parte solo il resto", caio.OrderAsk:Owed(order)[SHARD], 4)

-- ------------------------------------------------------------ quello che manca

print("\n== manca qualcosa ==")
fill({ SHARD, 8 })
begin({ { CRUSADER, 2 } })
openTrade("Tizio Rossi"); run(3)
t("da solo non mette niente", stacks(), "- - - - - -")
t("dice cosa manca", bar(), "You still miss 4 Righteous Orb.")
t("e offre di mettere il resto", button(), "Add the rest")
caio.TradeBar.frame.button._scripts.OnClick(); run(3)
t("con il clic mette quello che c'e'", stacks(), "8 - - - - -")
t("e il bottone non c'e' piu': non resta altro da mettere", button(), nil)
complete("message"); deliver()
t("dati in parte", order.status .. " " .. tostring(order.given[SHARD]), "accepted 8")
t("restano le orb", need(ORB), 4)

-- ------------------------------------------------------------ non si fa

print("\n== annullato, sconosciuti, gia' accettato ==")
fill({ SHARD, 8 }, { ORB, 4 })
begin({ { CRUSADER, 2 } })
openTrade("Tizio Rossi"); run(3)
cancelTrade()
t("annullato: niente e' dato", order.status .. tostring(next(order.given or {})), "acceptednil")
openTrade("Sempronio Neri"); run(3)
t("con un altro la finestra resta com'e'", stacks(), "- - - - - -")
complete("message")
t("e non conta per l'ordine", order.status, "accepted")
openTrade("Tizio Rossi")
_G.AcceptTrade(); fire("TRADE_ACCEPT_UPDATE", 1, 0); run(3)
t("accettato subito: non tocca piu' niente", stacks(), "- - - - - -")
closeTrade(); run(6)
cursor = { stack = bag[1] }
openTrade("Tizio Rossi"); run(2)
t("con qualcosa sul cursore aspetta", stacks(), "- - - - - -")
cursor = nil; run(3)
t("e poi riparte", stacks(), "4 8 - - - -")
closeTrade(); run(6)
stubborn = true
openTrade("Tizio Rossi"); run(6)
t("se il gioco non prende l'oggetto lo dice", bar(),
  "The game did not take an item: drag it in by hand, it counts all the same.")
t("e il cursore torna libero", cursor, nil)
window[3] = bag[1]; window[4] = bag[2]; fire("TRADE_PLAYER_ITEM_CHANGED", 3)
t("messi a mano: la striscia se ne accorge", bar(), "All the materials are in. Check them, then click Trade.")
complete("message"); deliver()
t("e contano lo stesso", order.status, "sent")

print("\n== borse piene, opzione spenta, senza risposta ==")
BAG_SIZE = 2
fill({ SHARD, 20 }, { ORB, 4 })
begin({ { CRUSADER, 2 } })
openTrade("Tizio Rossi"); run(3)
t("mette le orb e si ferma sulla pila da dividere", stacks(), "4 - - - - -")
t("dicendo perche'", bar(), "A stack has to be split and your bags are full.")
BAG_SIZE = 24
closeTrade(); run(6)
caio.db.profile.orders.fillTrades = false
openTrade("Tizio Rossi"); run(3)
t("spenta: non mette niente", stacks(), "- - - - - -")
t("ma il bottone c'e'", button(), "Add")
caio.TradeBar.frame.button._scripts.OnClick(); run(3)
t("e riempie", stacks(), "4 8 - - - -")
closeTrade()

fill({ SHARD, 8 }, { ORB, 4 })
begin({ { CRUSADER, 2 } }, false)
openTrade("Tizio Rossi"); run(3)
t("Tizio non ha ancora risposto: niente", stacks() .. tostring(bar()), "- - - - - -nil")
tizio.OrderAsk:Answer(inc.key, true); deliver(); run(3)
t("accetta con lo scambio aperto: si riempie", stacks(), "4 8 - - - -")
closeTrade(); run(6)
begin({ { CRUSADER, 2 } }, false)
fill({ SHARD, 8 }, { ORB, 4 })
openTrade("Tizio Rossi"); run(1)
window[1], window[2] = bag[1], bag[2]
complete("message"); deliver()
t("dati a mano senza una risposta: tutto, quindi vale", order.status .. "/" .. inc.status, "sent/materials")

print("\n== Tizio ha una parte e rinuncia ==")
fill({ SHARD, 8 }, { ORB, 4 })
begin({ { CRUSADER, 2 } })
caio.OrderAsk:AddGiven(order, { [SHARD] = 8 }); deliver()
t("li puo' rimandare per posta", tizio.OrderStore:CanRefuse(inc), true)
t("e da questo lato torna libera la riga", (caio.OrderStore:SetStatus(order, "returned", "Returned by the crafter")), true)
t("con tutti i materiali da avere", need(SHARD), 8)

-- ------------------------------------------------------------ l'artigiano da' i pezzi

local function crafterBegin(rows)
  begin(rows, true, true)
  caio.OrderAsk:Given(order.key); deliver()
  printed = {}
end
local function cast(spellID) fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-1", spellID) end
local function said() return plain(printed[#printed]) end

print("\n== i pezzi finiti ==")
fill({ ELIXIR, 5 }, { ELIXIR, 5 })
crafterBegin({ { ELIXIR, 7 } })
openTrade("Caio Bianchi"); run(3)
t("in borsa ma non craftati per lui: non si mettono da soli", stacks(), "- - - - - -")
t("la striscia lo dice", bar(), "You have for them: 7 Elixir of Superior Defense.")
t("e offre il bottone", button(), "Add")
closeTrade(); run(6)
tizio.OrderStore:RecordCraft(inc.key, ELIXIR, 7); deliver()
openTrade("Caio Bianchi"); run(3)
t("craftati: entrano", stacks(), "5 2 - - - -")
t("e la striscia dice di guardare", bar(), "Everything you crafted is in. Check it, then click Trade.")
t("a nome di chi", plain(tizio.TradeBar.frame.title._text), "Order for Caio Bianchi")
cancelTrade()
t("annullato: l'ordine resta", inc.status .. tostring(next(inc.handed or {})), "craftingnil")
openTrade("Caio Bianchi"); run(3)
complete("message"); deliver()
t("dato tutto: l'ordine si chiude da solo", inc.status .. tostring(inc.handedOver), "closedtrue")
t("anche da Caio", order.status .. "/" .. order.closedFrom, "closed/delivered")
t("in chat lo dice", said(), "Everything for Caio Bianchi is done: the order is closed.")

print("\n== otto anelli, sei posti ==")
fill({ RING, 1 }, { RING, 1 }, { RING, 1 }, { RING, 1 }, { RING, 1 }, { RING, 1 }, { RING, 1 }, { RING, 1 })
crafterBegin({ { RING, 8 } })
tizio.OrderStore:RecordCraft(inc.key, RING, 8)
openTrade("Caio Bianchi"); run(6)
t("sei nella finestra", stacks(), "1 1 1 1 1 1")
t("e due al prossimo", bar(), "The window is full. For the next trade: 2 Gem Studded Band.")
complete("message"); deliver()
t("dati sei", inc.status .. tostring(inc.handed[RING]), "crafting6")
t("in chat cosa resta", said(), "Still to do for Caio Bianchi: 2 Gem Studded Band.")
t("per posta partirebbero solo gli altri due", tizio.Crafting:DeliveryItems(inc)[RING], 2)
openTrade("Caio Bianchi"); run(3)
t("il secondo scambio mette quelli", stacks(), "1 1 - - - -")
complete("silent"); deliver()
t("e chiude, anche senza il messaggio del gioco", inc.status, "closed")

print("\n== gli incantamenti ==")
fill()
crafterBegin({ { CRUSADER, 2 }, { AGILITY, 1 } })
openTrade("Caio Bianchi"); run(3)
t("la striscia dice cosa incantare", bar(), "To enchant: 2x Enchant Weapon - Crusader, Enchant Weapon - Agility.")
t("e non c'e' niente da mettere", button(), nil)
cast(20034); theirEnchant = "Crusader"
t("lanciato non e' ancora fatto", tostring(inc.crafted[CRUSADER]), "nil")
complete("message"); deliver()
t("scambio andato: uno fatto", inc.crafted[CRUSADER], 1)
t("in chat cosa resta", said(), "Still to do for Caio Bianchi: Enchant Weapon - Crusader, Enchant Weapon - Agility.")
theirEnchant = nil
openTrade("Caio Bianchi"); run(3)
cast(20034); theirEnchant = "Crusader"
cancelTrade()
t("annullato: non conta", inc.crafted[CRUSADER], 1)
openTrade("Caio Bianchi"); run(3)
complete("message"); cast(20034); deliver()
t("il lancio contato a scambio andato vale lo stesso", inc.crafted[CRUSADER], 2)
openTrade("Caio Bianchi"); run(3)
cast(23800)
complete("message"); deliver()
t("l'ultimo chiude l'ordine da solo", inc.status, "closed")
t("e Caio lo sa", order.status, "closed")
t("una volta sola", (function() cast(23800) return inc.crafted[AGILITY] end)(), 1)

print("\n== quando non si e' sicuri ==")
crafterBegin({ { CRUSADER, 1 } })
theirEnchant = nil
openTrade("Caio Bianchi"); run(3)
cast(20034); theirEnchant = "Crusader"
complete("silent"); deliver()
t("il gioco non dice com'e' finita: si conta", inc.crafted[CRUSADER], 1)
t("ma l'ordine lo chiude l'artigiano", inc.status, "crafting")
crafterBegin({ { CRUSADER, 1 } })
theirEnchant = nil
openTrade("Caio Bianchi"); run(3)
cast(20034)
complete("message"); deliver()
t("sull'oggetto non c'era niente: idem", inc.status .. inc.crafted[CRUSADER], "crafting1")
crafterBegin({ { CRUSADER, 1 } })
openTrade("Sempronio Neri"); run(1)
cast(20034); run(6)
t("scambiando con un altro conta come sempre", inc.crafted[CRUSADER], 1)
closeTrade(); run(6)

print("\n== oggetti e incantamenti insieme ==")
fill({ ELIXIR, 2 })
crafterBegin({ { ELIXIR, 2 }, { CRUSADER, 1 } })
tizio.OrderStore:RecordCraft(inc.key, ELIXIR, 2)
theirEnchant = nil
openTrade("Caio Bianchi"); run(3)
t("mette i pezzi e dice cosa incantare", bar(),
  "Everything you crafted is in. Check it, then click Trade.\nTo enchant: Enchant Weapon - Crusader.")
cast(20034); theirEnchant = "Crusader"
complete("message"); deliver()
t("uno scambio solo per tutto", stacks and inc.status, "closed")
begin({ { ELIXIR, 1 } }, false, true)
openTrade("Caio Bianchi"); run(3)
t("non ancora accettato: niente striscia", bar(), nil)
closeTrade()

-- ------------------------------------------------------------ il mio pezzo da incantare

-- Tizio incanta il pezzo, e lo scambio va: da lui l'ordine conta un craft in
-- piu', e finito si chiude (dalla sua parte e' la sezione "gli incantamenti").
local function enchanted(recipeKey, how)
  myEnchant = RECIPES[recipeKey].label
  complete(how or "message")
  myEnchant = nil
  for _, one in ipairs(tizio.OrderStore:List("in", true)) do
    for _, line in ipairs(one.lines) do
      if line.recipeKey == recipeKey and tizio.OrderStore:Remaining(one, recipeKey) > 0 then
        tizio.OrderStore:RecordCraft(one.key, recipeKey, 1)
        if #select(2, tizio.Crafting:TradePieces(one)) == 0 then tizio.OrderStore:HandOver(one.key) end
        return deliver()
      end
    end
  end
end
local function bottom() return window[7] and NAMES[window[7].itemID] or "-" end

print("\n== tre richieste, uno scambio di materiali, tre incantamenti (la prova del 30/12) ==")
worn = { [5] = ROBE, [8] = BOOTS, [10] = GLOVES }
fill({ DUST, 20 })
begin({ { STAMINA, 1 } })
for _, recipeKey in ipairs({ MINOR, FISHING }) do
  clock = clock + 20
  caio.ShoppingList:OrderFrom(recipeKey, "Enchanting", "Tizio Rossi", 1)
  caio.OrderAsk:Ask("Tizio Rossi"); deliver()
end
for _, one in ipairs(tizio.OrderStore:List("in")) do tizio.OrderAsk:Answer(one.key, true) end
deliver()
openTrade("Tizio Rossi"); run(3)
t("prima i materiali, tutti insieme", stacks(), "6 - - - - -")
t("e nessun pezzo: non li ha ancora", bottom(), "-")
complete("message"); deliver()
openTrade("Tizio Rossi"); run(3)
t("poi la veste, da sola", bottom() .. " " .. stacks(), "Brown Robe - - - - - -")
t("la striscia lo dice", bar(),
  "Brown Robe is in the bottom slot for Enchant Chest - Inferior Stamina. Once it's enchanted, click Trade.")
t("e di chi si tratta", plain(caio.TradeBar.frame.title._text), "Enchants by Tizio Rossi")
enchanted(STAMINA)
openTrade("Tizio Rossi"); run(3)
t("poi gli stivali", bottom(), "Old Boots")
cancelTrade()
openTrade("Tizio Rossi"); run(3)
t("annullato: ancora gli stivali", bottom(), "Old Boots")
enchanted(MINOR, "early")
openTrade("Tizio Rossi"); run(3)
t("poi i guanti", bottom(), "Old Gloves")
enchanted(FISHING)
local open = 0
for _, one in ipairs(caio.OrderStore:List("out", true)) do if one.ask then open = open + 1 end end
t("tre ordini chiusi", open, 0)
openTrade("Tizio Rossi"); run(3)
t("finito: niente pezzo ne' striscia", bottom() .. tostring(bar()), "-nil")
closeTrade()

print("\n== un ordine solo, due spade da incantare uguali ==")
worn = { [5] = ROBE, [16] = SWORD }
fill({ DUST, 1 }, { SHARD, 8 }, { ORB, 4 })
begin({ { CRUSADER, 2 }, { STAMINA, 1 } })
openTrade("Tizio Rossi"); run(3); complete("message"); deliver()
openTrade("Tizio Rossi"); run(3)
t("la spada che impugna", bottom(), "Old Sword")
enchanted(CRUSADER)
t("una fatta", order.enchanted[CRUSADER], 1)
openTrade("Tizio Rossi"); run(3)
t("la stessa non la rimette: passa alla veste", bottom(), "Brown Robe")
enchanted(STAMINA)
openTrade("Tizio Rossi"); run(3)
t("la seconda spada la deve mettere lui", bottom(), "-")
t("e lo legge", bar(), "Put the item for Enchant Weapon - Crusader in the bottom slot.")
t("senza bottone", button(), nil)
window[7] = { itemID = SWORD, count = 1 }; fire("TRADE_PLAYER_ITEM_CHANGED", 7)
t("messa a mano", bar(), "Your item is in the bottom slot. Once it's enchanted, click Trade.")
enchanted(CRUSADER)
t("contata anche quella, e l'ordine si chiude", order.enchanted[CRUSADER] .. order.status, "2closed")

print("\n== pezzo sbagliato, opzione spenta, il gioco non lo prende ==")
local function readyFor(recipeKey)
  fill({ DUST, 20 }, { SHARD, 20 }, { ORB, 4 })
  begin({ { recipeKey, 1 } })
  openTrade("Tizio Rossi"); run(3); complete("message"); deliver()
end
worn = { [16] = SWORD, [17] = SWORD }
readyFor(MINOR)
openTrade("Tizio Rossi"); run(3)
t("senza stivali addosso non mette altro", bottom(), "-")
closeTrade(); run(6)
worn = { [8] = BOOTS }
caio.db.profile.orders.fillTrades = false
openTrade("Tizio Rossi"); run(3)
t("spenta: non lo mette", bottom() .. " " .. tostring(button()), "- Add")
caio.TradeBar.frame.button._scripts.OnClick(); run(3)
t("con il bottone si'", bottom(), "Old Boots")
closeTrade(); run(6)
caio.db.profile.orders.fillTrades = true
stubborn = true
openTrade("Tizio Rossi"); run(6)
t("non preso: torna addosso", bottom() .. tostring(cursor), "-nil")
t("e la striscia dice di metterlo a mano", bar(), "Put the item for Enchant Boots - Minor Stamina in the bottom slot.")
stubborn = nil
closeTrade(); run(6)
openTrade("Sempronio Neri"); run(3)
t("con un altro non mette niente", bottom() .. tostring(bar()), "-nil")
closeTrade()

print(fails == 0 and "\nTUTTO OK" or ("\nFALLITI: " .. fails))
os.exit(fails == 0 and 0 or 1)
