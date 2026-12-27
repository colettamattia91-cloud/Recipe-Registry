-- La spedizione degli ordini: il testo delle buste (MailCompose) e la coda che
-- spedisce da sola (MailSend), contro borse e cassetta finte.
--
-- La forma delle chiamate finte viene dal codice Blizzard di Forever (build
-- 71542: MailFrame.lua, ContainerDocumentation) e dal Send.lua di TSM 4.15.14,
-- che su Forever spedisce allo stesso modo.

local fails = 0
local function t(label, got, want)
  local ok = (got == want)
  if not ok then fails = fails + 1 end
  print(string.format("%-4s %-62s %s", ok and "ok" or "FAIL", label, tostring(got)))
end

-- ------------------------------------------------------------ timer finti

local timers
local function freshTimers() timers = {} end
local function fireTimers(rounds)
  for _ = 1, rounds or 200 do
    if #timers == 0 then return end
    local due = timers
    timers = {}
    for _, timer in ipairs(due) do
      if not timer.cancelled then timer.fn() end
    end
  end
end

local messages
local function freshAddon()
  freshTimers()
  messages = 0
  _G.RecipeRegistry = {
    NewModule = function()
      return {
        RegisterEvent = function() end,
        SendMessage = function() messages = messages + 1 end,
        -- AceTimer accetta una funzione o il nome di un metodo del modulo
        ScheduleTimer = function(self, fn, delay)
          if type(fn) == "string" then
            local method = fn
            fn = function() self[method](self) end
          end
          local timer = { fn = fn, delay = delay }; timers[#timers + 1] = timer; return timer
        end,
        CancelTimer = function(_, timer) if timer then timer.cancelled = true end end,
      }
    end,
    Data = { GetPlayerKey = function() return "Caio Bianchi" end },
    db = { profile = { orders = {} } },
  }
  _G.RecipeRegistryOrdersDB = nil
  dofile("Orders/MailCodec.lua")
  dofile("Orders/OrderStates.lua")
  dofile("Orders/MailPlan.lua")
  dofile("Orders/OrderStore.lua")
  dofile("Orders/MailCompose.lua")
  dofile("Orders/MailSend.lua")
  dofile("Orders/MailScan.lua")
  local Addon = _G.RecipeRegistry
  Addon.OrderStore:OnInitialize()
  return Addon
end

local NAMES = {
  recipe = function(key) return ({ [13510] = "Flask of the Titans", [13444] = "Major Mana Potion" })[key] end,
  item = function(id) return ({ [8846] = "Gromsblood", [13423] = "Stonescale Oil", [8925] = "Crystal Vial",
    [13463] = "Dreamfoil", [13467] = "Icecap" })[id] end,
}

-- ------------------------------------------------------------ il testo

local Addon = freshAddon()
local Compose, Codec = Addon.OrdersMailCompose, Addon.OrdersMailCodec

print("== il testo delle buste ==")
local order = {
  id = "efgh", requester = "Caio Bianchi", lines = { { recipeKey = 13510, qty = 2 } },
  materials = { [8846] = 60, [13423] = 20 }, crafterSupplies = { [8925] = true },
}
local subject, body = Compose.Build(order, { kind = "mat", to = "Tizio Rossi" }, 1, 2, { [8846] = 60 }, NAMES)
t("oggetto", subject, "Craft order #efgh (1/2): 2x Flask of the Titans")
t("saluta per nome", body:match("^[^\n]*"), "Hi Tizio,")
t("dice cosa c'e' nella busta", body:find("In this mail (1 of 2): 60 Gromsblood.", 1, true) ~= nil, true)
t("dice cosa mette l'artigiano", body:find("From your side: Crystal Vial.", 1, true) ~= nil, true)
t("dice a chi rimandare", body:find("send the result to Caio Bianchi", 1, true) ~= nil, true)
local marker = Codec.Decode(body)
t("il marcatore si rilegge", marker and marker.kind .. " " .. marker.batch .. "/" .. marker.of, "mat 1/2")
t("entro 500 caratteri", #body <= 500, true)

local all = { id = "zz22", requester = "Caio Bianchi", lines = { { recipeKey = 13444, qty = 5 } },
  materials = {}, crafterSupplies = { [13463] = true, [13467] = true } }
subject, body = Compose.Build(all, { kind = "req", to = "Tizio Rossi" }, nil, nil, {}, NAMES)
t("richiesta: una busta, senza (n/N)", subject, "Craft order #zz22: 5x Major Mana Potion")
t("tutto dell'artigiano: lo dice", body:find("You provide all the materials.", 1, true) ~= nil, true)
t("e non promette materiali", body:find("In this mail", 1, true), nil)
t("il marcatore e' una richiesta", Codec.Decode(body).kind, "req")

local two = { id = "ab34", requester = "Caio Bianchi",
  lines = { { recipeKey = 13510, qty = 1 }, { recipeKey = 13444, qty = 10 } }, materials = { [8846] = 30 }, crafterSupplies = {} }
subject = Compose.Build(two, { kind = "mat", to = "Tizio Rossi" }, 1, 1, { [8846] = 30 }, NAMES)
t("due ricette: l'oggetto le conta", subject, "Craft order #ab34: 2 recipes")
subject, body = Compose.Build(order, { kind = "req", to = "Tizio Rossi" }, nil, nil, {}, {})
t("senza nomi: la chiave, non un errore", body:find("2x recipe 13510", 1, true) ~= nil, true)

-- Un reagente che fa l'artigiano (riga part): la richiesta lo chiede a parte,
-- la consegna e il rifiuto non lo nominano, e l'oggetto non lo conta.
local withPart = { id = "pp11", requester = "Caio Bianchi",
  lines = { { recipeKey = 13444, qty = 3, part = true }, { recipeKey = 13510, qty = 2 } },
  materials = { [8846] = 30 }, crafterSupplies = {} }
subject, body = Compose.Build(withPart, { kind = "mat", to = "Tizio Rossi" }, 1, 1, { [8846] = 30 }, NAMES)
t("part: l'oggetto conta solo cio' che si ordina", subject, "Craft order #pp11: 2x Flask of the Titans")
t("part: chiede di craftare", body:find("could you craft 2x Flask of the Titans for me?", 1, true) ~= nil, true)
t("part: chiede il reagente a parte",
  body:find("Please craft the reagents for it too: 3x Major Mana Potion.", 1, true) ~= nil, true)
t("part: il marcatore lo porta", Codec.Decode(body).lines[1].part, true)
subject, body = Compose.Build(withPart, { kind = "dlv", to = "Caio Bianchi" }, 1, 1, { [13510] = 2 }, NAMES)
t("part: la consegna non lo nomina", body:find("Major Mana Potion", 1, true), nil)
t("part: la consegna dice l'ordine", body:find("here is your order: 2x Flask of the Titans.", 1, true) ~= nil, true)
subject, body = Compose.Build(withPart, { kind = "ret", to = "Caio Bianchi" }, 1, 1, { [8846] = 30 }, NAMES)
t("part: il rifiuto non lo nomina", body:find("Major Mana Potion", 1, true), nil)
subject, body = Compose.Build(order, { kind = "req", to = "Tizio Rossi" }, nil, nil, {}, NAMES)
t("senza part: nessuna riga di reagenti", body:find("reagents for it", 1, true), nil)

-- Un ordine lungo. Il testo per le persone si accorcia per gradi e non perde
-- mai a chi va il risultato: fino al 27/12 quattro ricette con otto materiali
-- bastavano a tagliare l'ultima riga, che era proprio quella.
print("== un ordine lungo ==")
do -- body e subject suoi: il caso dopo usa quelli di sopra
local subject, body
local LONG = {
  recipe = function(key) return ({ [18560] = "Mooncloth Robe", [18451] = "Felcloth Robe",
    [18455] = "Bottomless Bag", [18457] = "Robe of the Archmage", [18447] = "Mooncloth Vest",
    [18452] = "Mooncloth Circlet", [18436] = "Robe of Winter Night", [18454] = "Gloves of Spell Mastery" })[key] end,
  item = function(id) return ({ [14048] = "Bolt of Runecloth", [14342] = "Mooncloth", [14256] = "Felcloth",
    [14227] = "Ironweb Spider Silk", [12809] = "Guardian Stone", [14344] = "Large Brilliant Shard",
    [12662] = "Demonic Rune", [7080] = "Essence of Water", [7076] = "Essence of Earth",
    [12360] = "Arcanite Bar", [13926] = "Golden Pearl", [8153] = "Wildvine" })[id] end,
}
local KEYS = { 18560, 18451, 18455, 18457, 18447, 18452, 18436, 18454 }
local ITEMS = { 14048, 14342, 14256, 14227, 12809, 14344, 12662, 7080, 7076, 12360, 13926, 8153 }
local function longOrder(nLines, nItems, recipient)
  local lines, mail = {}, {}
  for i = 1, nLines do lines[i] = { recipeKey = KEYS[i], qty = 1 + i % 3 } end
  for i = 1, nItems do mail[ITEMS[i]] = 10 + i end
  return { id = "LG7Q2M", requester = "Caio Bianchi", recipient = recipient, lines = lines,
    materials = mail, crafterSupplies = {} }, mail
end
local function human(b) return (Codec.HumanText(b)) end

local medium, mediumMail = longOrder(4, 8)
subject, body = Compose.Build(medium, { kind = "mat", to = "Tizio Rossi" }, 1, 1, mediumMail, LONG)
t("4 ricette e 8 materiali: entro 500", #body <= 500, true)
t("dice ancora a chi mandare il risultato", body:find("Please send the result to Caio Bianchi.", 1, true) ~= nil, true)
t("nomina tutte e quattro le ricette", body:find("2x Robe of the Archmage for me?", 1, true) ~= nil, true)
t("i materiali senza elenco", body:find("All the materials are in this mail.", 1, true) ~= nil, true)
t("niente taglio a meta'", human(body):find("%.%.%.$"), nil)
t("il marcatore porta tutti gli allegati", (function()
  local n = 0; for _ in pairs(Codec.Decode(body).items) do n = n + 1 end; return n end)(), 8)

local big, bigMail = longOrder(8, 12, "Sempronio Verdi")
subject, body = Compose.Build(big, { kind = "mat", to = "Tizio Rossi" }, 1, 2, bigMail, LONG)
t("8 ricette, 12 materiali, a un alt: entro 500", #body <= 500, true)
t("dice l'alt", body:find("Please send the result to Sempronio Verdi.", 1, true) ~= nil, true)
t("le ricette in piu' si contano", body:match("and (%d+) more for me%?") ~= nil, true)
t("la busta dice che e' una parte", body:find("This mail has part of the materials (1 of 2).", 1, true) ~= nil, true)
t("finisce con Thanks!", human(body):match("[^\n]*$"), "Thanks!")
t("il marcatore ha tutte le ricette", #Codec.Decode(body).lines, 8)
t("e l'alt", Codec.Decode(body).recipient, "Sempronio Verdi")

subject, body = Compose.Build(big, { kind = "dlv", to = "Caio Bianchi" }, 1, 1, { [18560] = 2 }, LONG)
t("consegna lunga: entro 500", #body <= 500, true)
t("consegna lunga: niente taglio", human(body):find("%.%.%.$"), nil)
subject, body = Compose.Build(big, { kind = "ret", to = "Caio Bianchi" }, 2, 2, bigMail, LONG)
t("restituzione lunga: dice quale busta", body:find("Returning your materials (2 of 2)", 1, true) ~= nil, true)
t("restituzione lunga: niente taglio", human(body):find("%.%.%.$"), nil)
end

-- La busta aperta: chi ha l'addon non vede l'etichetta ne' il marcatore.
local shown = {}
_G.InboxFrame = { openMailID = 1 }
_G.OpenMailBodyText = { SetText = function(self, text, ignoreMarkup) shown.text, shown.raw = text, ignoreMarkup end }
Addon.MailScan:SetApi({ Text = function() return body end })
Addon.MailScan:CleanOpenMail()
t("busta aperta: niente marcatore", shown.text and shown.text:find("RR1;", 1, true), nil)
t("ne' etichetta", shown.text and shown.text:find(Codec.FOOTER, 1, true), nil)
t("la lettera resta", shown.text and shown.text:find("^Hi Tizio,") ~= nil, true)
t("scritta senza markup, come fa il gioco", shown.raw, true)
shown.text = nil
Addon.MailScan:SetApi({ Text = function() return "Hi,\nsee you tonight." end })
Addon.MailScan:CleanOpenMail()
t("una lettera normale non si tocca", shown.text, nil)
_G.InboxFrame, _G.OpenMailBodyText = nil, nil

-- ------------------------------------------------------------ borse e cassetta finte

local function fakeGame(bags)
  local game = {
    bags = bags, cursor = nil, attachments = {}, sent = {}, composeText = "",
    sendShowing = nil, money = 100000, price = 30, pending = false,
    known = { ["Tizio Rossi"] = true }, splitLands = true, mailResult = "MAIL_SEND_SUCCESS",
  }
  local api = {}
  function api.ReadBags()
    local slots, free, locked = {}, {}, {}
    for bag = 0, 1 do
      for slot = 1, 8 do
        local s = game.bags[bag] and game.bags[bag][slot]
        if s then
          if not s.locked then slots[#slots + 1] = { bag = bag, slot = slot, itemID = s.itemID, count = s.count }
          else locked[s.itemID] = (locked[s.itemID] or 0) + s.count end
        else
          free[#free + 1] = { bag = bag, slot = slot }
        end
      end
    end
    return slots, free, locked
  end
  function api.SlotInfo(bag, slot)
    local s = game.bags[bag] and game.bags[bag][slot]
    return s and { itemID = s.itemID, count = s.count, locked = s.locked } or nil
  end
  function api.Split(bag, slot, count)
    local s = game.bags[bag][slot]
    s.count = s.count - count
    game.cursor = { itemID = s.itemID, count = count }
  end
  function api.Pickup(bag, slot)
    game.bags[bag] = game.bags[bag] or {}
    local s = game.bags[bag][slot]
    if game.cursor and not s then
      if game.splitLands then
        game.bags[bag][slot] = { itemID = game.cursor.itemID, count = game.cursor.count }
      end
      game.cursor = nil
    elseif not game.cursor and s then
      s.locked = true
      game.cursor = { itemID = s.itemID, count = s.count, bag = bag, slot = slot }
    end
  end
  function api.CursorHasItem() return game.cursor ~= nil end
  function api.ClearCursor()
    if game.cursor and game.cursor.bag then game.bags[game.cursor.bag][game.cursor.slot].locked = nil end
    game.cursor = nil
  end
  function api.IsTSMMailingShown() return game.tsmShown == true end
  function api.Attach()
    if game.cursor then
      game.attachments[#game.attachments + 1] = game.cursor
      game.cursor = nil
      if game.tsmSendTab then api.ClearSendMail() end   -- la scheda Send di TSM se lo prende
      if game.extraAttach then
        game.attachments[#game.attachments + 1] = { itemID = 4306, count = 1 }
        game.extraAttach = nil
      end
    end
  end
  function api.Attachments()
    local items = {}
    for _, a in ipairs(game.attachments) do items[a.itemID] = (items[a.itemID] or 0) + a.count end
    return items, #game.attachments
  end
  function api.ComposeText() return game.composeText end
  function api.ClearSendMail()
    for _, a in ipairs(game.attachments) do
      if a.bag then game.bags[a.bag][a.slot].locked = nil end
    end
    game.attachments = {}
    game.cleared = (game.cleared or 0) + 1
  end
  function api.SetSendMailShowing(shown) game.sendShowing = shown end
  function api.IsSendTabShown() return false end
  function api.IsCommandPending() return game.pending end
  function api.Price() return game.price end
  function api.Money() return game.money end
  function api.SendMail(to, subj, text)
    game.sent[#game.sent + 1] = { to = to, subject = subj, body = text, items = (api.Attachments()), count = #game.attachments }
    if game.staleThenFail and #game.sent == 2 then
      -- un MAIL_SUCCESS in ritardo della prima busta, poi il server rifiuta questa
      timers[#timers + 1] = { fn = function() game.addon.MailSend:OnWaitEvent("MAIL_SUCCESS") end }
      timers[#timers + 1] = { fn = function()
        timers[#timers + 1] = { fn = function() game.addon.MailSend:OnWaitEvent("MAIL_FAILED") end }
      end }
      return
    end
    local function deliver()
      if game.post then
        local box = game.post[to] or {}
        game.post[to] = box
        box[#box + 1] = { sender = game.name, subject = subj, body = text, items = (api.Attachments()) }
      end
      for _, a in ipairs(game.attachments) do
        if a.bag then game.bags[a.bag][a.slot] = nil end
      end
      game.attachments = {}
      game.money = game.money - game.price
    end
    if game.secureConfirm then
      -- il server chiede conferma; il giocatore accetta, o chiude la finestra
      timers[#timers + 1] = { fn = function()
        if game.secureConfirm == "accept" then
          timers[#timers + 1] = { fn = function()
            deliver()
            game.addon.MailSend:OnWaitEvent("MAIL_SEND_SUCCESS")
          end }
        end
        game.addon.MailSend:OnWaitEvent("SECURE_TRANSFER_CONFIRM_SEND_MAIL")
      end }
      return
    end
    local result = game.mailResult
    if result == "MAIL_SEND_SUCCESS" then
      deliver()
    end
    if result then
      timers[#timers + 1] = { fn = function() game.addon.MailSend:OnWaitEvent(result) end }
      if result == "MAIL_SEND_SUCCESS" and game.bothEvents then
        -- il secondo evento, in ritardo di un giro
        timers[#timers + 1] = { fn = function()
          timers[#timers + 1] = { fn = function() game.addon.MailSend:OnWaitEvent("MAIL_SUCCESS") end }
        end }
      end
    elseif game.silentSuccess then
      -- partita, ma l'evento non arriva: Blizzard ha svuotato la scheda
      for _, a in ipairs(game.attachments) do
        if a.bag then game.bags[a.bag][a.slot] = nil end
      end
      game.attachments = {}
    end
  end
  api.RecipeName = NAMES.recipe
  api.ItemName = NAMES.item
  function api.IsKnownRecipient(name) return game.known[name] == true end
  return game, api
end

local function stack(itemID, count) return { itemID = itemID, count = count } end

local function setup(bags)
  Addon = freshAddon()
  local game, api = fakeGame(bags)
  game.addon = Addon
  Addon.MailSend:OnInitialize()
  Addon.MailSend:SetApi(api)
  return Addon.OrderStore, Addon.MailSend, game
end

local function run(Send)
  Send:Start()
  fireTimers()
  return Send:GetProgress()
end

-- ------------------------------------------------------------ la coda

print("\n== una busta, con una pila da dividere ==")
local Store, Send, game = setup({ [0] = { stack(8846, 20), stack(8846, 20), stack(8846, 20), stack(13423, 15), stack(13423, 10) } })
local o = Store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = 13510, qty = 2 } },
  materials = { [8846] = 60, [13423] = 20 }, crafterSupplies = { [8925] = true } })
t("cassetta chiusa: non parte", select(2, Send:Start()), "closed")
Send:OnMailShow()
local progress = run(Send)
t("finito", progress.reason, "done")
t("una busta spedita", #game.sent, 1)
t("a Tizio", game.sent[1].to, "Tizio Rossi")
t("con 60 Gromsblood", game.sent[1].items[8846], 60)
t("e 20 Stonescale Oil", game.sent[1].items[13423], 20)
t("in cinque allegati (20+20+20, 15, 5 diviso)", game.sent[1].count, 5)
t("nelle borse restano 5 Stonescale Oil", game.bags[0][5] and game.bags[0][5].count, 5)
t("il marcatore dice busta 1 di 1", Codec.Decode(game.sent[1].body).batch .. "/" .. Codec.Decode(game.sent[1].body).of, "1/1")
t("l'ordine e' spedito", o.status, "sent")
t("la scheda di invio torna com'era", game.sendShowing, false)
t("niente piu' in coda", #Store:PendingJobs(), 0)

print("\n== piu' di dodici pile: due buste ==")
local many = {}
for i = 1, 8 do many[i] = stack(13463, 1) end
local more = {}
for i = 1, 8 do more[i] = stack(13467, 1) end
Store, Send, game = setup({ [0] = many, [1] = more })
o = Store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = 13444, qty = 8 } },
  materials = { [13463] = 8, [13467] = 8 } })
Send:OnMailShow()
progress = run(Send)
t("finito", progress.reason, "done")
t("due buste", #game.sent, 2)
t("la prima con dodici allegati", game.sent[1].count, 12)
t("la seconda con quattro", game.sent[2].count, 4)
t("e dice 2 di 2", Codec.Decode(game.sent[2].body).batch .. "/" .. Codec.Decode(game.sent[2].body).of, "2/2")
t("l'oggetto dice (2/2)", game.sent[2].subject, "Craft order #" .. o.id .. " (2/2): 8x Major Mana Potion")
t("tutto spedito", o.status, "sent")

print("\n== la cassetta si chiude a meta' ==")
Store, Send, game = setup({ [0] = many, [1] = more })
for i = 1, 8 do many[i] = stack(13463, 1); more[i] = stack(13467, 1) end
game.bags = { [0] = many, [1] = more }
o = Store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = 13444, qty = 8 } },
  materials = { [13463] = 8, [13467] = 8 } })
game.mailResult = nil   -- il server non ha ancora risposto alla prima busta
Send:OnMailShow()
Send:Start()
t("la prima busta e' partita", #game.sent, 1)
Send:OnMailClosed()
fireTimers()
progress = Send:GetProgress()
t("si ferma: cassetta chiusa", progress.reason, "closed")
t("la busta senza risposta non conta come spedita", (Store:NextEnvelope(Store:JobsFor(o.key)[1])), 1)
t("l'ordine resta in coda", o.status, "queued")

print("\n== i paletti ==")
Store, Send, game = setup({ [0] = { stack(8846, 20) } })
o = Store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = 13510, qty = 1 } }, materials = { [8846] = 30 } })
Send:OnMailShow()
progress = run(Send)
t("mancano materiali: si ferma", progress.reason, "missing")
t("e dice quali", progress.detail and progress.detail[8846], 10)
t("niente spedito", #game.sent, 0)

local held = stack(8846, 30)
held.locked = true
Store, Send, game = setup({ [0] = { held } })
Store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = 13510, qty = 1 } }, materials = { [8846] = 30 } })
Send:OnMailShow()
progress = run(Send)
t("in borsa ma bloccati: lo dice, non 'mancano'", progress.reason, "locked")
t("e dice quali", progress.detail and progress.detail[8846], 30)
t("niente spedito neanche cosi'", #game.sent, 0)

print("\n== le borse vere: anche quella dei reagenti ==")
Addon = freshAddon()
Addon.MailSend.api = nil
Addon.MailSend:OnInitialize()
local real = Addon.MailSend.api
local bagsSeen = {
  [0] = { { itemID = 8846, stackCount = 5 }, false },
  [5] = { { itemID = 2589, stackCount = 10 }, false },
  [1] = { { itemID = 2589, stackCount = 4, isLocked = true } },
}
_G.NUM_BAG_SLOTS, _G.NUM_TOTAL_EQUIPPED_BAG_SLOTS = 4, 5
_G.C_Container = {
  GetContainerNumSlots = function(bag) return bagsSeen[bag] and #bagsSeen[bag] or 0 end,
  GetContainerNumFreeSlots = function(bag) return 0, bag == 5 and 0 or 0 end,
  GetContainerItemInfo = function(bag, slot)
    local v = bagsSeen[bag] and bagsSeen[bag][slot]
    return v or nil
  end,
}
local slots, free, locked = real.ReadBags()
local found = {}
for _, s in ipairs(slots) do found[#found + 1] = s.bag .. ":" .. s.itemID .. "x" .. s.count end
t("le pile: zaino e borsa dei reagenti", table.concat(found, " "), "0:8846x5 5:2589x10")
t("gli spazi liberi solo nelle borse normali", #free, 1)
t("la pila bloccata si conta a parte", locked[2589], 4)
_G.C_Container, _G.NUM_BAG_SLOTS, _G.NUM_TOTAL_EQUIPPED_BAG_SLOTS = nil, nil, nil

Store, Send, game = setup({ [0] = { stack(8846, 30) } })
Store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = 13510, qty = 1 } }, materials = { [8846] = 30 } })
game.composeText = "Tizio Rossi"
Send:OnMailShow()
t("una lettera scritta a mano: non parte", select(2, Send:Start()), "compose-in-use")
game.composeText = ""
game.attachments = { { itemID = 1, count = 1 } }
t("allegati messi a mano: non parte", select(2, Send:Start()), "compose-in-use")
game.attachments = {}
game.known["Tizio Rossi"] = nil
progress = run(Send)
t("destinatario fuori dal registro: si ferma", progress.reason, "recipient")
t("niente spedito", #game.sent, 0)

Store, Send, game = setup({ [0] = { stack(8846, 40) } })
Store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = 13510, qty = 1 } }, materials = { [8846] = 30 } })
for slot = 2, 8 do game.bags[0][slot] = stack(4306, 1) end
game.bags[1] = {}
for slot = 1, 8 do game.bags[1][slot] = stack(4306, 1) end
Send:OnMailShow()
progress = run(Send)
t("da dividere con le borse piene: si ferma", progress.reason, "no-free-slot")

Store, Send, game = setup({ [0] = { stack(8846, 40) } })
Store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = 13510, qty = 1 } }, materials = { [8846] = 30 } })
game.splitLands = false
Send:OnMailShow()
progress = run(Send)
t("la pila divisa non arriva: si ferma", progress.reason, "split-timeout")
t("e la scheda si svuota", game.cleared ~= nil, true)
t("la pila originale e' ancora li'", game.bags[0][1].count, 10)

Store, Send, game = setup({ [0] = { stack(8846, 30) } })
Store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = 13510, qty = 1 } }, materials = { [8846] = 30 } })
game.money = 10
Send:OnMailShow()
progress = run(Send)
t("senza soldi per il francobollo: si ferma", progress.reason, "money")
t("e gli allegati tornano nelle borse", game.bags[0][1].locked, nil)

Store, Send, game = setup({ [0] = { stack(8846, 30) } })
Store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = 13510, qty = 1 } }, materials = { [8846] = 30 } })
game.mailResult = "MAIL_FAILED"
Send:OnMailShow()
progress = run(Send)
t("il server rifiuta: si ferma", progress.reason, "mail-failed")

Store, Send, game = setup({ [0] = { stack(8846, 30) } })
Store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = 13510, qty = 1 } }, materials = { [8846] = 30 } })
game.extraAttach = true
Send:OnMailShow()
progress = run(Send)
t("un allegato in piu' nella scheda: si ferma", progress.reason, "attach-mismatch")
t("e non spedisce niente", #game.sent, 0)

print("\n== l'esito della busta ==")
many, more = {}, {}
for i = 1, 8 do many[i] = stack(13463, 1); more[i] = stack(13467, 1) end
Store, Send, game = setup({ [0] = many, [1] = more })
o = Store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = 13444, qty = 8 } },
  materials = { [13463] = 8, [13467] = 8 } })
game.bothEvents = true
Send:OnMailShow()
progress = run(Send)
t("due eventi per busta: due buste, non tre", #game.sent, 2)
t("e l'ordine e' spedito", o.status, "sent")

many, more = {}, {}
for i = 1, 8 do many[i] = stack(13463, 1); more[i] = stack(13467, 1) end
Store, Send, game = setup({ [0] = many, [1] = more })
o = Store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = 13444, qty = 8 } },
  materials = { [13463] = 8, [13467] = 8 } })
game.staleThenFail = true
Send:OnMailShow()
progress = run(Send)
t("un esito vecchio non conta: il rifiuto vero si', si ferma", progress.reason, "mail-failed")
t("la seconda busta non risulta spedita", (Store:NextEnvelope(Store:JobsFor(o.key)[1])), 2)
t("e l'ordine resta da spedire", o.status, "queued")

Store, Send, game = setup({ [0] = { stack(8846, 30) } })
o = Store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = 13510, qty = 1 } }, materials = { [8846] = 30 } })
game.mailResult = nil
game.silentSuccess = true
Send:OnMailShow()
progress = run(Send)
t("evento perso ma scheda svuotata: partita", progress.reason, "done")
t("e l'ordine non si rispedisce", o.status, "sent")

Store, Send, game = setup({ [0] = { stack(8846, 30) } })
o = Store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = 13510, qty = 1 } }, materials = { [8846] = 30 } })
game.mailResult = nil
Send:OnMailShow()
progress = run(Send)
t("evento perso e allegati ancora li': si ferma", progress.reason, "timeout")
t("l'ordine resta da spedire", o.status, "queued")

print("\n== partire all'apertura ==")
Store, Send, game = setup({ [0] = { stack(13463, 15), stack(13467, 10) } })
o = Store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = 13444, qty = 5 } },
  materials = { [13463] = 15 } })
Addon.db.profile.orders.sendOnOpen = true
Send:OnMailShow()
fireTimers()
t("all'apertura parte da sola", #game.sent, 1)
t("con i materiali", game.sent[1].count, 1)
t("e l'ordine e' spedito", o.status, "sent")
local o2 = Store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = 13444, qty = 2 } },
  materials = { [13467] = 10 } })
Addon.db.profile.orders.sendOnOpen = nil
Send:OnMailShow()
fireTimers()
t("senza l'opzione non parte da sola", #game.sent, 1)
progress = run(Send)
t("con il clic parte", #game.sent, 2)
t("anche il secondo e' spedito", o2.status, "sent")

-- ------------------------------------------------------------ due giocatori

-- Ognuno con il suo addon, il suo archivio, le sue borse; in mezzo un ufficio
-- postale finto, che consegna nella cassetta del destinatario quello che parte.
local post = {}

local function inboxApi(name, game)
  game.textReads = 0
  local function box() return post[name] or {} end
  return {
    NumItems = function() return #box() end,
    Header = function(i)
      local m = box()[i]
      local n = 0
      for _ in pairs(m.items or {}) do n = n + 1 end
      return { sender = m.sender, subject = m.subject, itemCount = n, wasReturned = m.wasReturned == true,
        cod = m.cod or 0, isGM = m.isGM == true }
    end,
    -- Il "posto" di un allegato e' il suo itemID: basta a ritrovarlo.
    FirstAttachment = function(i)
      for id in pairs(box()[i].items or {}) do return id end
      return nil
    end,
    Take = function(i, slot)
      local m = box()[i]
      local bag = game.bags[1] or {}
      game.bags[1] = bag
      bag[#bag + 1] = { itemID = slot, count = m.items[slot] }
      m.items[slot] = nil
      game.taken = (game.taken or 0) + 1
    end,
    FreeBagSlots = function() return game.freeSlots or 10 end,
    CursorHasItem = function() return false end,
    Text = function(i) game.textReads = game.textReads + 1; return box()[i].body end,
    Items = function(i)
      local out = {}
      for id, count in pairs(box()[i].items or {}) do out[id] = count end
      return out
    end,
    ResolveMember = function(n) return n end,
    RecipeName = NAMES.recipe,
  }
end

-- take: l'addon prende da solo gli allegati delle buste d'ordine. Le prove
-- piu' vecchie lo spengono, e prendono a mano con takeAll come un giocatore
-- che ha tolto l'opzione.
local function player(name, bags, take)
  local Store, Send, game = setup(bags)
  local A = Addon
  A.db.profile.orders.takeMaterials = take == true
  A.Data.GetPlayerKey = function() return name end
  A.Print = function(_, text) game.printed = game.printed or {}; game.printed[#game.printed + 1] = text end
  game.name, game.post = name, post
  game.known = { ["Caio Bianchi"] = true, ["Tizio Rossi"] = true }
  A.MailScan:OnInitialize()
  A.MailScan:SetApi(inboxApi(name, game))
  return { addon = A, store = Store, send = Send, scan = A.MailScan, game = game }
end

-- Prende gli allegati della posta e li mette in borsa, come il giocatore.
local function takeAll(p)
  local bag = p.game.bags[1] or {}
  p.game.bags[1] = bag
  for _, mail in ipairs(post[p.game.name] or {}) do
    for id, count in pairs(mail.items or {}) do
      bag[#bag + 1] = stack(id, count)
    end
    mail.items = {}
  end
end

local function mailbox(p)
  p.send:OnMailShow()
  p.scan:OnMailShow()
  fireTimers()
  return p.scan.lastEvents or {}
end

print("\n== andata e ritorno: Caio ordina, Tizio rifiuta e rimanda ==")
local caio = player("Caio Bianchi", { [0] = { stack(8846, 60), stack(13423, 20), stack(8925, 5) } })
local caioOrder = caio.store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = 13510, qty = 2 } },
  materials = { [8846] = 60, [13423] = 20 }, crafterSupplies = { [8925] = true } })
local tizio = player("Tizio Rossi", { [0] = {} })

mailbox(caio)
caio.send:Start(); fireTimers()
t("Caio: spedito", caioOrder.status, "sent")
t("nella cassetta di Tizio c'e' una busta", #(post["Tizio Rossi"] or {}), 1)
t("e in chat lo dice, con l'id", caio.game.printed and caio.game.printed[1],
  "Sent 1 mail: order #" .. caioOrder.id .. " to Tizio Rossi.")

local events = mailbox(tizio)
t("Tizio: una novita'", #events, 1)
t("e' un ordine nuovo", events[1] and events[1].what, "new-order")
local incoming = tizio.store:List("in")[1]
t("Tizio: l'ordine c'e'", incoming and incoming.key, "in:Caio Bianchi:" .. caioOrder.id)
t("da Caio", incoming and incoming.requester, "Caio Bianchi")
t("i materiali sono arrivati tutti", incoming and incoming.status, "materials")
t("60 Gromsblood arrivati", incoming and incoming.arrived[8846], 60)
t("e sa che il vial lo mette lui", incoming and incoming.crafterSupplies[8925], true)
t("e in chat lo dice", tizio.game.printed and tizio.game.printed[1], "New craft order from Caio Bianchi: 2x Flask of the Titans.")

events = mailbox(tizio)
t("riaprire la cassetta: niente di nuovo", #events, 0)

takeAll(tizio)
t("rifiuta", tizio.store:Refuse(incoming.key), true)
t("stato: rifiutato", incoming.status, "refused")
tizio.send:Start(); fireTimers()
t("Tizio: in chat la restituzione", tizio.game.printed[#tizio.game.printed],
  "Sent 1 mail: the materials of order #" .. caioOrder.id .. " back to Caio Bianchi.")
t("Tizio: rimandato: chiuso da solo", incoming.status, "closed")
t("Tizio: rimandato", incoming.closedFrom, "returned")
local back = post["Caio Bianchi"] and post["Caio Bianchi"][1]
t("a Caio torna una busta", back ~= nil, true)
t("con i 60 Gromsblood", back and back.items[8846], 60)
t("che dice il perche'", back and back.body:find("I can't craft 2x Flask of the Titans, sorry.", 1, true) ~= nil, true)

events = mailbox(caio)
t("Caio: la restituzione", events[1] and events[1].what, "returned")
t("Caio: stato restituito: chiuso da solo", caioOrder.status, "closed")
t("Caio: stato restituito", caioOrder.closedFrom, "returned")
t("e in chat", caio.game.printed and caio.game.printed[#caio.game.printed], "Tizio Rossi can't craft your order (2x Flask of the Titans) and sent it back.")

print("\n== l'esito dell'invio in chat ==")
local MailSend = Addon.MailSend
t("piu' buste di un lavoro contano insieme", MailSend.SentText({
  { kind = "mat", to = "Tizio Rossi", orderId = "K7Q2MD", count = 2 },
  { kind = "dlv", to = "Caio Bianchi", orderId = "ABC234", count = 1 } }),
  "Sent 3 mails: order #K7Q2MD to Tizio Rossi (2 mails), the result of order #ABC234 to Caio Bianchi.")
t("niente partito: niente frase", MailSend.SentText({}), nil)
local reported = {}
local savedPrint = Addon.Print
Addon.Print = function(_, text) reported[#reported + 1] = text end
MailSend:Report({ reason = "closed", mails = { { kind = "req", to = "Tizio Rossi", orderId = "K7Q2MD", count = 1 } } })
t("fermato a meta': cosa e' partito e perche'", reported[1],
  "Sent 1 mail: order #K7Q2MD to Tizio Rossi. Then sending stopped: The mailbox was closed.")
MailSend:Report({ reason = "money", mails = {} })
t("fermato subito", reported[2], "Craft order mails not sent: Not enough money for the postage.")
Addon.Print = savedPrint

print("\n== il Send di una riga parte da solo, il Send in fondo non prende le righe ==")
post = {}
caio = player("Caio Bianchi", { [0] = { stack(8846, 90), stack(13463, 20) } })
dofile("Orders/ShoppingPlanner.lua")
local earlier = caio.store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = 13444, qty = 5 } },
  materials = { [13463] = 15 } })
local rowEntry = { recipeKey = 13510, crafter = "Tizio Rossi" }
local otherEntry = { recipeKey = 13444, crafter = "Tizio Rossi" }
local fakeRows = { taken = {} }
function fakeRows:ReadyOrderRows(only)
  local out = {}
  for _, r in ipairs({
    { entry = rowEntry, crafter = "Tizio Rossi", recipeKey = 13510, qty = 3, send = { [8846] = 90 }, supplies = {}, mode = "mail" },
    { entry = otherEntry, crafter = "Tizio Rossi", recipeKey = 13444, qty = 1, send = { [13463] = 3 }, supplies = {}, mode = "mail" },
  }) do
    if (only == nil or r.entry == only) and not self.taken[r.entry] then out[#out + 1] = r end
  end
  return out
end
function fakeRows:TakeRows(entries) for _, e in ipairs(entries) do self.taken[e] = true end end
Addon.ShoppingList = fakeRows
t("lontano dalla cassetta la riga non parte", select(2, caio.send:SendRow(rowEntry)), "closed")
mailbox(caio)
t("una riga che non e' pronta: lo dice", select(2, caio.send:SendRow({ recipeKey = 1 })), "not-ready")
t("Send di una riga", caio.send:SendRow(rowEntry), true)
fireTimers()
local rowMail = post["Tizio Rossi"] or {}
t("parte una busta sola", #rowMail, 1)
t("con i suoi Gromsblood", rowMail[1] and rowMail[1].items[8846], 90)
t("la riga esce dalla lista", fakeRows.taken[rowEntry], true)
t("l'altra riga resta", fakeRows.taken[otherEntry], nil)
t("l'ordine di prima aspetta il suo Send", #caio.store:JobsFor(earlier.key) > 0 and not caio.store:JobsFor(earlier.key)[1].sent, true)
t("Send in fondo: c'e' la coda", caio.send:HasWork(), true)
caio.send:SendAll(); fireTimers()
t("parte l'ordine di prima", #(post["Tizio Rossi"] or {}), 2)
t("non la riga pronta", fakeRows.taken[otherEntry], nil)
t("coda vuota: niente da fare, anche con una riga pronta", caio.send:HasWork(), false)
Addon.ShoppingList = nil

print("\n== una busta con piu' di quello che promette ==")
post = {}
caio = player("Caio Bianchi", { [0] = { stack(8846, 30) } })
caioOrder = caio.store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = 13510, qty = 1 } },
  materials = { [8846] = 30 } })
mailbox(caio); caio.send:Start(); fireTimers()
post["Tizio Rossi"][1].items[8846] = 35    -- 5 Gromsblood che l'elenco non dice
tizio = player("Tizio Rossi", { [0] = {} })
events = mailbox(tizio)
incoming = tizio.store:List("in")[1]
t("si vede", events[1] and events[1].what, "mismatch")
t("l'ordine non avanza da solo", incoming.status, "received")
t("e sa quanti in piu'", incoming.warning and incoming.warning.diff[8846], 5)
t("accettato com'e'", tizio.store:AcceptMaterials(incoming.key), true)
t("va avanti", incoming.status, "materials")

-- Caio manda 30 Gromsblood a Tizio; restituisce Tizio, con la busta in cassetta.
local function orderTo(tizioBags)
  post = {}
  caio = player("Caio Bianchi", { [0] = { stack(8846, 30) } })
  caioOrder = caio.store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = 13510, qty = 1 } },
    materials = { [8846] = 30 } })
  mailbox(caio); caio.send:Start(); fireTimers()
  return player("Tizio Rossi", tizioBags or { [0] = {} })
end

print("\n== busta gia' svuotata quando l'addon la legge ==")
tizio = orderTo()
takeAll(tizio)                               -- un altro addon, o un clic prima dell'addon
events = mailbox(tizio)
incoming = tizio.store:List("in")[1]
t("l'ordine c'e'", events[1] and events[1].what, "new-order")
t("nessun avviso", incoming.warning, nil)
t("conta quello che dice l'elenco", incoming.arrived[8846], 30)
t("ma lo segna come non controllato", incoming.batches[1].checked, false)
t("e va avanti", incoming.status, "materials")
t("e lo scrive nella storia", (function()
  for _, entry in ipairs(incoming.history) do if entry.what:find("already emptied", 1, true) then return true end end
  return false end)(), true)

print("\n== svuotata a meta' ==")
tizio = orderTo()
post["Tizio Rossi"][1].items[8846] = 10
events = mailbox(tizio)
incoming = tizio.store:List("in")[1]
t("nessun avviso", incoming.warning, nil)
t("conta l'elenco, non i 10 rimasti", incoming.arrived[8846], 30)

print("\n== Open All: si legge prima che prenda il primo oggetto ==")
tizio = orderTo()
tizio.scan:OnMailShow()                      -- la lettura e' programmata, non ancora fatta
tizio.scan:OnOpeningAll(true)
incoming = tizio.store:List("in")[1]
t("letta subito", incoming ~= nil, true)
t("con gli allegati ancora dentro: controllata", incoming and incoming.batches[1].checked, true)
takeAll(tizio)
fireTimers()
t("svuotata dopo: niente di nuovo", #(tizio.scan.lastEvents or {}), 1)
t("niente avvisi", incoming.warning, nil)
tizio.scan:OnOpeningAll(false)
t("finito", tizio.scan.openingAll, false)

print("\n== un oggetto preso a mano, o da un altro addon ==")
tizio = orderTo()
tizio.scan:OnMailShow()
tizio.scan:ReadOne(1)
incoming = tizio.store:List("in")[1]
t("letta prima che sparisca", incoming and incoming.batches[1].checked, true)
tizio.scan:ReadOne(1)
t("una volta sola", #tizio.store:List("in"), 1)

print("\n== gli agganci ==")
do
  local savedHook, savedMail, savedTake, savedLoot = _G.hooksecurefunc, _G.C_Mail, _G.TakeInboxItem, _G.AutoLootMailItem
  _G.hooksecurefunc = function(a, b, c)
    local tbl, name, fn = a, b, c
    if type(a) == "string" then tbl, name, fn = _G, a, b end
    local original = tbl[name]
    tbl[name] = function(...) local r = { original(...) }; fn(...); return unpack(r) end
  end
  _G.C_Mail = { SetOpeningAll = function() end }
  local taken = {}
  _G.TakeInboxItem = function(index, slot) taken[#taken + 1] = index end
  _G.AutoLootMailItem = function(index) taken[#taken + 1] = index end
  tizio = orderTo()
  tizio.scan.hooked = nil
  tizio.scan:InstallHooks()
  tizio.scan:OnMailShow()
  _G.C_Mail.SetOpeningAll(true)
  t("SetOpeningAll: Open All in corso", tizio.scan.openingAll, true)
  t("e la busta e' gia' letta", #tizio.store:List("in"), 1)
  _G.C_Mail.SetOpeningAll(false)
  t("finito", tizio.scan.openingAll, false)
  tizio = orderTo()
  tizio.scan.hooked = nil
  tizio.scan:InstallHooks()
  tizio.scan:OnMailShow()
  _G.TakeInboxItem(1, 1)
  t("TakeInboxItem: il gioco prende l'oggetto", taken[#taken], 1)
  t("e la busta e' letta", #tizio.store:List("in"), 1)
  _G.hooksecurefunc, _G.C_Mail, _G.TakeInboxItem, _G.AutoLootMailItem = savedHook, savedMail, savedTake, savedLoot
end

print("\n== la coda e Open All ==")
post = {}
caio = player("Caio Bianchi", { [0] = { stack(8846, 30) } })
caioOrder = caio.store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = 13510, qty = 1 } },
  materials = { [8846] = 30 } })
caio.send:OnMailShow(); caio.scan:OnMailShow()
caio.scan:OnOpeningAll(true)
caio.send:Start(); fireTimers()
t("durante Open All non parte", caio.send:GetProgress().reason, "opening-all")
t("niente spedito", #(post["Tizio Rossi"] or {}), 0)
caio.scan:OnOpeningAll(false)
caio.send:Start(); fireTimers()
t("dopo, parte", caioOrder.status, "sent")

-- Open All cliccato mentre la coda divide una pila: niente e' ancora partito.
post = {}
caio = player("Caio Bianchi", { [0] = { stack(8846, 40) } })
caio.game.splitLands = false
caioOrder = caio.store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = 13510, qty = 1 } },
  materials = { [8846] = 30 } })
caio.send:OnMailShow(); caio.scan:OnMailShow()
caio.send:Start()
caio.scan:OnOpeningAll(true)
fireTimers()
t("prima della busta: si ferma", caio.send:GetProgress().reason, "opening-all")
t("niente spedito", #(post["Tizio Rossi"] or {}), 0)
t("l'ordine resta in coda", caioOrder.status, "queued")
t("e il modulo d'invio e' vuoto", #caio.game.attachments, 0)

-- Open All cliccato mentre la busta aspetta l'esito: e' gia' partita.
post = {}
caio = player("Caio Bianchi", { [0] = { stack(8846, 30) } })
caioOrder = caio.store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = 13510, qty = 1 } },
  materials = { [8846] = 30 } })
caio.send:OnMailShow(); caio.scan:OnMailShow()
caio.send:Start()
t("la busta e' consegnata al server", #(post["Tizio Rossi"] or {}), 1)
caio.scan:OnOpeningAll(true)
fireTimers()
t("si aspetta l'esito, poi si ferma", caio.send:GetProgress().reason, "opening-all")
t("e la busta conta come spedita", caioOrder.status, "sent")
caio.scan:OnOpeningAll(false)
caio.send:Start(); fireTimers()
t("il clic dopo non la rispedisce", #post["Tizio Rossi"], 1)

print("\n== la scheda Send di TSM ==")
Store, Send, game = setup({ [0] = { stack(13463, 15) } })
o = Store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = 13444, qty = 5 } }, materials = { [13463] = 15 } })
game.tsmShown, game.tsmSendTab = true, true
Send:OnMailShow()
progress = run(Send)
t("si ferma e dice perche'", progress.reason, "tsm-send-tab")
t("niente spedito", #game.sent, 0)
t("l'ordine resta in coda", o.status, "queued")
game.tsmShown = false
Send:OnMailShow()
progress = run(Send)
t("senza TSM a schermo: l'allegato che non entra", progress.reason, "attach-failed")
game.tsmSendTab = false
Send:OnMailShow()
progress = run(Send)
t("sulla scheda Inbox di TSM si spedisce", o.status, "sent")

print("\n== il server chiede conferma ==")
Store, Send, game = setup({ [0] = { stack(13463, 15) } })
o = Store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = 13444, qty = 5 } }, materials = { [13463] = 15 } })
game.secureConfirm = "accept"
Send:OnMailShow()
Send:Start()
fireTimers()
t("confermata: spedita", o.status, "sent")
t("una busta", #game.sent, 1)
Store, Send, game = setup({ [0] = { stack(13463, 15) } })
o = Store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = 13444, qty = 5 } }, materials = { [13463] = 15 } })
game.secureConfirm = "ignore"
Send:OnMailShow()
Send:Start()
fireTimers()
progress = Send:GetProgress()
t("non confermata: si ferma", progress.reason, "confirm-declined")
t("la busta resta da spedire", o.status, "queued")
t("il modulo d'invio e' vuoto", #game.attachments, 0)

print("\n== la cassetta chiusa mentre il gioco chiede conferma (27/12) ==")
Store, Send, game = setup({ [0] = { stack(13463, 15) } })
o = Store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = 13444, qty = 5 } }, materials = { [13463] = 15 } })
game.secureConfirm = "ignore"
Send:OnMailShow()
Send:Start()
for _ = 1, 100 do
  if Send:Confirming() then break end
  fireTimers(1)
end
t("chiede conferma", Send:Confirming(), true)
Send:OnMailShow()
t("una cassetta riaperta non azzera l'invio in corso", Send:GetProgress().running, true)
Send:OnMailClosed()
t("chiusa: si ferma subito", Send:GetProgress().reason, "closed")
t("e non la da' per partita", o.status, "queued")
t("la coda e' libera", Send:IsRunning(), false)
fireTimers()
t("i timer rimasti non rompono niente", o.status, "queued")

print("\n== Mail result e Refuse alla cassetta partono subito, loro soli ==")
Store, Send, game = setup({ [0] = { stack(13463, 15), stack(8846, 30) } })
local first = Store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = 13444, qty = 5 } }, materials = { [13463] = 15 } })
local second = Store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = 13510, qty = 1 } }, materials = { [8846] = 30 } })
t("lontano dalla cassetta resta in coda", Send:SendOrderNow(second.key), false)
Send:OnMailShow()
t("alla cassetta parte", Send:SendOrderNow(second.key), true)
fireTimers()
t("il suo ordine e' partito", second.status, "sent")
t("l'altro aspetta il Send", first.status, "queued")
t("niente da spedire: no", Send:SendOrderNow(second.key), false)

-- Il 27/12 un mestiere aperto alla cassetta ha chiuso la finestra della posta
-- senza MAIL_CLOSED: Mail result e' partito nel vuoto, 20 secondi muti, poi la
-- cassetta riaperta ha svuotato la scheda e la busta e' risultata spedita.
print("\n== la finestra della posta chiusa senza MAIL_CLOSED ==")
Store, Send, game = setup({ [0] = { stack(13463, 15) } })
o = Store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = 13444, qty = 5 } }, materials = { [13463] = 15 } })
game.frameShown = true
local hooked
Send.api.IsMailFrameShown = function() return game.frameShown end
Send.api.HookMailFrameHide = function(fn) hooked = fn; return true end
Send:OnMailShow()
t("si aggancia alla finestra della posta", type(hooked), "function")
game.frameShown = false
t("finestra chiusa: la cassetta non e' aperta", Send:IsMailboxOpen(), false)
t("Mail result resta in coda", Send:SendOrderNow(o.key), false)
t("Send dice perche'", select(2, Send:CanStart()), "closed")
t("nessuna busta nel vuoto", #game.sent, 0)
game.frameShown = true
Send:OnMailShow()
t("riaperta: si'", Send:IsMailboxOpen(), true)
hooked()
t("l'OnHide della finestra la chiude", Send.mailboxOpen, false)
hooked()
t("e due volte non rompe niente", Send.mailboxOpen, false)

print("\n== allegati spariti con la cassetta riaperta: non e' partita ==")
Store, Send, game = setup({ [0] = { stack(8846, 30) } })
o = Store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = 13510, qty = 1 } }, materials = { [8846] = 30 } })
game.mailResult = nil
local realSend = Send.api.SendMail
Send.api.SendMail = function(...)
  realSend(...)
  -- la cassetta si chiude e si riapre: il client rimette gli allegati in borsa
  timers[#timers + 1] = { fn = function() Send.api.ClearSendMail(); Send:OnMailShow() end, delay = 2 }
end
Send:OnMailShow()
Send:Start()
for _ = 1, 100 do
  if game.sent[1] then break end
  fireTimers(1)
end
t("la busta e' stata chiesta", #game.sent, 1)
local slowSeen
local due = timers
timers = {}
for _, timer in ipairs(due) do
  if not timer.cancelled and (timer.delay or 0) <= 3 then timer.fn() else timers[#timers + 1] = timer end
end
slowSeen = Send:GetProgress().slow
t("dopo 3 secondi senza risposta lo dice", slowSeen, true)
fireTimers()
progress = Send:GetProgress()
t("al timeout non la da' per partita", progress.reason, "timeout")
t("l'ordine resta da spedire", o.status, "queued")
t("e il segno del server lento se ne va", progress.slow, nil)
t("il materiale torna libero in borsa", game.bags[0][1] and game.bags[0][1].locked, nil)

print("\n== Mail result durante un invio: parte nello stesso giro ==")
Store, Send, game = setup({ [0] = { stack(13463, 15), stack(8846, 30) } })
first = Store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = 13444, qty = 5 } }, materials = { [13463] = 15 } })
second = Store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = 13510, qty = 1 } }, materials = { [8846] = 30 } })
local third = Store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = 13510, qty = 1 } }, materials = {} })
Send:OnMailShow()
t("parte il primo", Send:SendOrderNow(first.key), true)
t("in moto", Send:IsRunning(), true)
t("il secondo si aggiunge", Send:SendOrderNow(second.key), true)
fireTimers()
t("partiti tutti e due", first.status .. "," .. second.status, "sent,sent")
t("in un giro solo", Send:GetProgress().sent, 2)
t("quello non cliccato aspetta il Send", third.status, "queued")

print("\n== rifiutato quando non c'e' niente da rimandare ==")
post = {}
caio = player("Caio Bianchi", { [0] = {} })
caioOrder = caio.store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = 13510, qty = 1 } },
  crafterSupplies = { [8846] = true, [13423] = true } })
mailbox(caio); caio.send:Start(); fireTimers()
t("Caio: parte la sola richiesta", caioOrder.status, "sent")
tizio = player("Tizio Rossi", { [0] = {} })
events = mailbox(tizio)
incoming = tizio.store:List("in")[1]
t("Tizio: la richiesta", events[1] and events[1].what, "new-order")
t("i materiali li mette lui: resta ricevuto", incoming.status, "received")
t("rifiuta", tizio.store:Refuse(incoming.key), true)
tizio.send:Start(); fireTimers()
t("parte una busta di solo testo", post["Caio Bianchi"] and #post["Caio Bianchi"], 1)
t("senza oggetti", next(post["Caio Bianchi"][1].items or {}), nil)
events = mailbox(caio)
t("Caio: restituito: chiuso da solo", caioOrder.status, "closed")
t("Caio: restituito", caioOrder.closedFrom, "returned")

print("\n== rifiutato prima che parta tutto ==")
post = {}
caio = player("Caio Bianchi", { [0] = {} })
caioOrder = caio.store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = 13510, qty = 1 } },
  materials = { [8846] = 30 } })
t("Caio: in coda", #caio.store:PendingJobs(), 1)
post["Caio Bianchi"] = { { sender = "Tizio Rossi", subject = "Craft order " .. caioOrder.id .. ": 1x Flask of the Titans",
  body = "I can't craft it, sorry.\n" .. Codec.Encode({ orderId = caioOrder.id, kind = "ret", lines = { { recipeKey = 13510, qty = 1 } } }) } }
events = mailbox(caio)
t("Caio: restituito: chiuso da solo", caioOrder.status, "closed")
t("Caio: restituito", caioOrder.closedFrom, "returned")
t("quello che non e' partito non parte piu'", #caio.store:PendingJobs(), 0)

print("\n== una busta che fa saltare qualcosa non ferma le altre ==")
post = {}
tizio = player("Tizio Rossi", { [0] = {} })
local good = Codec.Encode({ orderId = "good", kind = "req", lines = { { recipeKey = 13510, qty = 1 } } })
post["Tizio Rossi"] = {
  { sender = "Caio Bianchi", subject = "Craft order bad2: 1x Flask", body = Codec.Encode({ orderId = "bad2", kind = "req", lines = { { recipeKey = 13510, qty = 1 } } }) },
  { sender = "Caio Bianchi", subject = "Craft order good: 1x Flask", body = good },
}
local record = tizio.store.RecordMail
tizio.store.RecordMail = function(self, mail)
  if mail.marker.orderId == "bad2" then error("boom") end
  return record(self, mail)
end
events = mailbox(tizio)
tizio.store.RecordMail = record
t("la seconda si legge lo stesso", events[1] and events[1].order.id, "good")

print("\n== la posta che non e' un ordine ==")
post = {}
tizio = player("Tizio Rossi", { [0] = {} })
post["Tizio Rossi"] = {
  { sender = "Sempronio", subject = "Hello", body = "RR1;o=abcd;k=req;r=1x1;b=0/0;i=;h=0000" },
  { sender = "Caio Bianchi", subject = "Craft order abcd: 1x Something", body = "no marker here" },
  { sender = "Postmaster", subject = "Craft order zzzz: returned", wasReturned = true,
    body = Codec.Encode({ orderId = "zzzz", kind = "req", lines = { { recipeKey = 1, qty = 1 } } }) },
}
events = mailbox(tizio)
t("nessuna novita'", #events, 0)
t("il testo di una lettera normale non si legge", tizio.game.textReads, 2)
t("nessun ordine creato", #tizio.store:List("in"), 0)

print("\n== consegna a un alt fuori dal registro ==")
post = {}
caio = player("Caio Bianchi", { [0] = { stack(8846, 30) } })
caioOrder = caio.store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = 13510, qty = 2 } },
  materials = { [8846] = 30 }, recipient = "Caio Alt" })
mailbox(caio); caio.send:Start(); fireTimers()
t("Caio: spedito", caioOrder.status, "sent")
t("la busta dice a chi va il risultato", post["Tizio Rossi"][1].body:find("send the result to Caio Alt", 1, true) ~= nil, true)
tizio = player("Tizio Rossi", { [0] = {} })
mailbox(tizio)
incoming = tizio.store:List("in")[1]
t("Tizio sa a chi va", incoming.recipient, "Caio Alt")
t("per posta", incoming.mode, "mail")
t("due craft fatti", tizio.store:RecordCraft(incoming.key, 13510, 2), true)
t("in lavorazione", incoming.status, "crafting")
tizio.game.bags[0][1] = stack(13510, 2)
t("consegna in coda", tizio.store:Deliver(incoming.key, { [13510] = 2 }), true)
t("Caio Alt non e' nel registro", tizio.game.known["Caio Alt"], nil)
tizio.send:Start(); fireTimers()
t("partita lo stesso: l'alt l'ha scelto Caio: chiuso da solo", incoming.status, "closed")
t("partita lo stesso: l'alt l'ha scelto Caio", incoming.closedFrom, "shipped")
local dlv = post["Caio Alt"] and post["Caio Alt"][1]
t("nella cassetta dell'alt", dlv and dlv.items[13510], 2)
t("e non in quella di Caio", #(post["Caio Bianchi"] or {}), 0)
-- l'alt e' sullo stesso account: l'archivio degli ordini e' lo stesso
caio.scan:SetApi(inboxApi("Caio Alt", caio.game))
events = mailbox(caio)
t("l'alt la legge: consegnato: chiuso da solo", caioOrder.status, "closed")
t("l'alt la legge: consegnato", caioOrder.closedFrom, "delivered")

print("\n== un altro nome sconosciuto resta fuori ==")
post = {}
caio = player("Caio Bianchi", { [0] = { stack(8846, 30) } })
caioOrder = caio.store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = 13510, qty = 1 } },
  materials = { [8846] = 30 } })
mailbox(caio); caio.send:Start(); fireTimers()
tizio = player("Tizio Rossi", { [0] = { stack(13510, 1) } })
mailbox(tizio)
incoming = tizio.store:List("in")[1]
incoming.requester = "Qualcuno Altro"      -- non nel registro, e nessun alt scelto
t("consegna in coda", tizio.store:Deliver(incoming.key, { [13510] = 1 }), true)
tizio.send:Start(); fireTimers()
t("non parte", incoming.status, "materials")
t("per il destinatario", tizio.send:GetProgress().reason, "recipient")

print("\n== di persona ==")
post = {}
caio = player("Caio Bianchi", { [0] = {} })
caioOrder = caio.store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = 13510, qty = 1 } },
  mode = "trade" })
mailbox(caio); caio.send:Start(); fireTimers()
t("la busta lo dice", post["Tizio Rossi"][1].body:find("trade the result in person", 1, true) ~= nil, true)
tizio = player("Tizio Rossi", { [0] = { stack(13510, 1) } })
mailbox(tizio)
incoming = tizio.store:List("in")[1]
t("Tizio lo sa", incoming.mode, "trade")
local ok, why = tizio.store:Deliver(incoming.key, { [13510] = 1 })
t("niente posta", why, "trade")
t("consegnato a mano", tizio.store:HandOver(incoming.key), true)
t("stato: chiuso da solo", incoming.status, "closed")
t("stato", incoming.closedFrom, "shipped")

print("\n== rifiutato con la consegna in coda ==")
post = {}
caio = player("Caio Bianchi", { [0] = { stack(8846, 30) } })
caioOrder = caio.store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = 13510, qty = 1 } },
  materials = { [8846] = 30 } })
mailbox(caio); caio.send:Start(); fireTimers()
tizio = player("Tizio Rossi", { [0] = { stack(13510, 1) } })
mailbox(tizio)
takeAll(tizio)
incoming = tizio.store:List("in")[1]
tizio.store:Deliver(incoming.key, { [13510] = 1 })
tizio.store:Refuse(incoming.key)
local kinds = {}
for _, job in ipairs(tizio.store:JobsFor(incoming.key)) do kinds[#kinds + 1] = job.kind end
t("resta solo la restituzione", table.concat(kinds, ","), "ret")
tizio.send:Start(); fireTimers()
t("rimandato: chiuso da solo", incoming.status, "closed")
t("rimandato", incoming.closedFrom, "returned")
t("a Caio torna il Gromsblood, non il flask", post["Caio Bianchi"][1].items[8846], 30)

print("\n== le buste d'ordine si svuotano da sole ==")
post = {}
caio = player("Caio Bianchi", { [0] = { stack(8846, 30), stack(13423, 10) } })
caioOrder = caio.store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = 13510, qty = 1 } },
  materials = { [8846] = 30, [13423] = 10 } })
mailbox(caio); caio.send:Start(); fireTimers()
post["Tizio Rossi"][#post["Tizio Rossi"] + 1] =
  { sender = "Sempronio", subject = "Ciao", body = "un regalo", items = { [2589] = 5 } }
tizio = player("Tizio Rossi", { [0] = {} }, true)
events = mailbox(tizio)
incoming = tizio.store:List("in")[1]
t("l'ordine si legge come prima", incoming and incoming.status, "materials")
t("due pile prese", tizio.game.taken, 2)
local bag = tizio.game.bags[1] or {}
local inBag = {}
for _, item in ipairs(bag) do inBag[item.itemID] = (inBag[item.itemID] or 0) + item.count end
t("30 Gromsblood in borsa", inBag[8846], 30)
t("e 10 Stonescale Oil", inBag[13423], 10)
t("la busta d'ordine e' vuota", next(post["Tizio Rossi"][1].items), nil)
t("la posta normale resta com'e'", post["Tizio Rossi"][2].items[2589], 5)
t("finito", tizio.scan.lastTaken and tizio.scan.lastTaken.reason, "done")
t("e lo dice", tizio.game.printed[#tizio.game.printed], "Took 2 item(s) from craft order mails.")
t("non legge l'ordine due volte", #tizio.store:List("in"), 1)
events = mailbox(tizio)
t("riaprire: niente da prendere", tizio.game.taken, 2)

post = {}
caio = player("Caio Bianchi", { [0] = { stack(8846, 30) } })
caio.store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = 13510, qty = 1 } }, materials = { [8846] = 30 } })
mailbox(caio); caio.send:Start(); fireTimers()
tizio = player("Tizio Rossi", { [0] = {} })
mailbox(tizio)
t("con l'opzione spenta non prende niente", tizio.game.taken, nil)
t("ma l'ordine si legge", tizio.store:List("in")[1].status, "materials")

tizio = player("Tizio Rossi", { [0] = {} }, true)
tizio.game.freeSlots = 0
mailbox(tizio)
t("borse piene: si ferma", tizio.scan.lastTaken and tizio.scan.lastTaken.reason, "bags-full")
t("e l'allegato resta in busta", post["Tizio Rossi"][1].items[8846], 30)
t("e lo dice", tizio.game.printed[#tizio.game.printed], "Your bags are full: the rest of the order mails waits in the mailbox.")

tizio.scan.taking = { taken = 0 }
local started, why = tizio.send:Start()
t("mentre prende, la coda non parte", started, false)
t("e dice perche'", why, "taking")
tizio.scan.taking = nil

print("\n== il mittente senza cognome ==")
Addon = freshAddon()
Addon.Data.GetMember = function(_, key) return key == "Tizio Rossi" and {} or nil end
Addon.Data.GetSortedMemberKeys = function() return { "Caio Bianchi", "Tizio Rossi", "Tizia Verdi" } end
Addon.MailScan:OnInitialize()
local resolve = Addon.MailScan.api.ResolveMember
t("il nome intero resta", resolve("Tizio Rossi"), "Tizio Rossi")
t("il solo nome diventa la chiave", resolve("Tizio"), "Tizio Rossi")
t("un nome sconosciuto resta com'e'", resolve("Nessuno"), "Nessuno")
Addon.Data.GetSortedMemberKeys = function() return { "Tizio Rossi", "Tizio Bianchi" } end
t("due con lo stesso nome: non si indovina", resolve("Tizio"), "Tizio")
t("SameName: nome e chiave", Addon.OrderStore.SameName("Tizio", "Tizio Rossi"), true)
t("SameName: due chiavi diverse", Addon.OrderStore.SameName("Tizio Rossi", "Tizio Bianchi"), false)

-- ------------------------------------------------------------ le buste che restano e quelle che tornano

-- Caio ordina un flask a Tizio, Tizio lo fa e lo consegna. Le buste restano
-- nelle due cassette, vuote, come le lascia chi non le cancella.
local function deliveredOrder(take)
  post = {}
  caio = player("Caio Bianchi", { [0] = { stack(8846, 30) } }, take)
  caioOrder = caio.store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = 13510, qty = 1 } },
    materials = { [8846] = 30 } })
  mailbox(caio); caio.send:Start(); fireTimers()
  tizio = player("Tizio Rossi", { [0] = {} }, take)
  mailbox(tizio)
  if not take then takeAll(tizio) end
  incoming = tizio.store:List("in")[1]
  tizio.store:RecordCraft(incoming.key, 13510, 1)
  tizio.game.bags[0][1] = stack(13510, 1)
  tizio.store:Deliver(incoming.key, { [13510] = 1 })
  tizio.send:Start(); fireTimers()
end

local function printed(p) return #(p.game.printed or {}) end
local function said(p, text)
  for _, line in ipairs(p.game.printed or {}) do if line == text then return true end end
  return false
end

print("\n== le buste lette restano in cassetta ==")
deliveredOrder(true)
t("Tizio: consegnato, chiuso", incoming.status, "closed")
mailbox(caio)
t("Caio: consegnato, chiuso", caioOrder.status, "closed")
t("Caio: il flask preso dalla busta", caio.game.taken, 1)
local before = { tizio = #incoming.history, caio = #caioOrder.history, said = printed(tizio) + printed(caio),
  taken = (tizio.game.taken or 0) + (caio.game.taken or 0), messages = messages }
local news = 0
for _ = 1, 3 do news = news + #mailbox(tizio) + #mailbox(caio) end
t("tre aperture per parte: nessuna novita'", news, 0)
t("Tizio: storia uguale", #incoming.history, before.tizio)
t("Caio: storia uguale", #caioOrder.history, before.caio)
t("stati uguali", incoming.status .. "/" .. caioOrder.status, "closed/closed")
t("niente in chat", printed(tizio) + printed(caio), before.said)
t("niente da prendere", (tizio.game.taken or 0) + (caio.game.taken or 0), before.taken)
t("le buste sono ancora li'", #post["Tizio Rossi"] + #post["Caio Bianchi"], 2)
t("un ordine per parte", #tizio.store:List("in") + #caio.store:List("out"), 2)

print("\n== buste di ordini usciti dalla History ==")
tizio.store.MAX_CLOSED, caio.store.MAX_CLOSED = 0, 0
t("Tizio: l'ordine esce dalla History", tizio.store.PruneClosed(tizio.store.db), 1)
t("Caio: anche il suo", caio.store.PruneClosed(caio.store.db), 1)
tizio.store.MAX_CLOSED, caio.store.MAX_CLOSED = 50, 50
t("Tizio: ne resta la chiave", tizio.store.db.gone[incoming.key] ~= nil, true)
news = #mailbox(tizio) + #mailbox(caio)
t("riaprire: nessuna novita'", news, 0)
t("Tizio: l'ordine non torna", tizio.store:GetOrder(incoming.key), nil)
t("Caio: nemmeno il suo", caio.store:GetOrder(caioOrder.key), nil)

print("\n== segnato come ricevuto, poi arriva la busta ==")
post = {}
caio = player("Caio Bianchi", { [0] = { stack(8846, 30) } })
caioOrder = caio.store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = 13510, qty = 1 } },
  materials = { [8846] = 30 } })
mailbox(caio); caio.send:Start(); fireTimers()
t("Caio lo segna come ricevuto", caio.store:Close(caioOrder.key, "Marked as received"), true)
tizio = player("Tizio Rossi", { [0] = {} })
mailbox(tizio); takeAll(tizio)
incoming = tizio.store:List("in")[1]
tizio.store:RecordCraft(incoming.key, 13510, 1)
tizio.game.bags[0][1] = stack(13510, 1)
tizio.store:Deliver(incoming.key, { [13510] = 1 }); tizio.send:Start(); fireTimers()
events = mailbox(caio)
t("la busta si vede una volta", events[1] and events[1].what, "delivered")
t("l'ordine resta chiuso", caioOrder.status, "closed")
t("com'era stato chiuso", caioOrder.closedFrom, "sent")
t("riaprire: niente", #mailbox(caio), 0)

-- La busta torna al mittente: dopo 30 giorni con gli oggetti dentro, o con
-- Return. Il server la rimette nella cassetta di chi l'ha spedita, a nome di
-- chi la rimanda.
local function bounce(from, index)
  local m = table.remove(post[from], index or 1)
  post[m.sender] = post[m.sender] or {}
  table.insert(post[m.sender], { sender = from, subject = m.subject, body = m.body, items = m.items,
    wasReturned = true })
end

print("\n== i materiali tornano indietro ==")
post = {}
caio = player("Caio Bianchi", { [0] = { stack(8846, 30), stack(13463, 15) } }, true)
caioOrder = caio.store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = 13510, qty = 1 } },
  materials = { [8846] = 30 } })
mailbox(caio); caio.send:Start(); fireTimers()
local other = caio.store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = 13444, qty = 5 } },
  materials = { [13463] = 15 } })
bounce("Tizio Rossi")
events = mailbox(caio)
t("Caio: la busta tornata si vede", events[1] and events[1].what, "bounced")
t("l'ordine e' tornato: chiuso", caioOrder.status, "closed")
t("da tornato", caioOrder.closedFrom, "returned")
t("e lo dice in chat", said(caio, "Your craft order #" .. caioOrder.id
  .. " to Tizio Rossi (1x Flask of the Titans) came back unopened, with its materials."), true)
t("i Gromsblood si riprendono da soli", caio.game.taken, 1)
t("e sono in borsa", caio.game.bags[1] and caio.game.bags[1][1] and caio.game.bags[1][1].count, 30)
t("l'altro ordine non si tocca", other.status, "queued")
t("e la sua busta aspetta ancora", #caio.store:PendingJobs(), 1)
t("non e' un ordine da fare", Addon.MailScan.IsIncoming(events[1]), false)
t("riaprire: niente", #mailbox(caio), 0)

print("\n== il risultato torna indietro ==")
deliveredOrder(true)
t("Tizio: consegnato", incoming.closedFrom, "shipped")
bounce("Caio Bianchi")
events = mailbox(tizio)
t("Tizio: la busta tornata si vede", events[1] and events[1].what, "bounced")
t("l'ordine resta chiuso", incoming.status, "closed")
t("e lo dice la storia", incoming.history[#incoming.history].what, "The result came back unopened")
t("e la chat", said(tizio, "The result of Caio Bianchi's order (1x Flask of the Titans) came back unopened."), true)
t("il flask torna in borsa da solo", tizio.game.taken, 2)
t("non e' un ordine da fare", Addon.MailScan.IsIncoming(events[1]), false)
t("riaprire: niente", #mailbox(tizio), 0)

print("\n== tornata dall'alt, o da un nome che non torna ==")
incoming.recipient = "Caio Alt"
local event = tizio.store:RecordMail({ sender = "Caio Alt", returned = true,
  marker = { kind = "dlv", orderId = incoming.id, batch = 2 } })
t("dall'alt a cui andava", event and event.order, incoming)
event = tizio.store:RecordMail({ sender = "Qualcuno", returned = true,
  marker = { kind = "dlv", orderId = incoming.id, batch = 3 } })
t("un nome diverso, un solo ordine con quell'id", event and event.order, incoming)
event = tizio.store:RecordMail({ sender = "Tizio Rossi", returned = true,
  marker = { kind = "req", orderId = "NOPE22", batch = 0 } })
t("un ordine che non conosco: niente", event, nil)

print("\n== una busta tornata che non e' di un mio ordine ==")
post = {}
tizio = player("Tizio Rossi", { [0] = {} }, true)
post["Tizio Rossi"] = {
  { sender = "Caio Bianchi", subject = "Craft order #ZZZZ22: 1x Flask", wasReturned = true, items = { [8846] = 5 },
    body = Codec.Encode({ orderId = "ZZZZ22", kind = "mat", batch = 1, of = 1, items = { [8846] = 5 },
      lines = { { recipeKey = 13510, qty = 1 } } }) },
}
events = mailbox(tizio)
t("nessuna novita'", #events, 0)
t("e gli oggetti restano dove sono", tizio.game.taken, nil)

print("\n== l'artigiano rimanda i materiali con Return ==")
post = {}
caio = player("Caio Bianchi", { [0] = { stack(8846, 30) } })
caioOrder = caio.store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = 13510, qty = 1 } },
  materials = { [8846] = 30 } })
mailbox(caio); caio.send:Start(); fireTimers()
tizio = player("Tizio Rossi", { [0] = {} })          -- senza presa automatica: Return c'e'
mailbox(tizio)
incoming = tizio.store:List("in")[1]
t("Tizio: materiali arrivati", incoming.status, "materials")
tizio.scan:OnReturnMail(1)                           -- l'aggancio dopo ReturnInboxItem(1)
bounce("Tizio Rossi", 1)
t("Tizio: e' un rifiuto, chiuso", incoming.status, "closed")
t("da rifiutato e rimandato", incoming.closedFrom, "returned")
t("non resta niente da spedire", #tizio.store:PendingJobs(), 0)
t("e non e' un ordine da fare", Addon.MailScan.IsIncoming(tizio.scan.lastEvents[1]), false)
local notes = #incoming.history
post["Tizio Rossi"] = { { sender = "Caio Bianchi", subject = "Craft order #" .. caioOrder.id .. ": 1x Flask",
  items = {}, body = post["Caio Bianchi"][#post["Caio Bianchi"]].body } }
tizio.scan:OnReturnMail(1)
t("due volte conta una", #incoming.history, notes)
events = mailbox(caio)
t("Caio: tornato", caioOrder.closedFrom, "returned")

print("\n== Return di una busta su piu' buste ==")
post = {}
tizio = player("Tizio Rossi", { [0] = {} })
local twoBody = function(n)
  return Codec.Encode({ orderId = "TWO222", kind = "mat", batch = n, of = 2, items = { [8846] = 10 },
    lines = { { recipeKey = 13510, qty = 1 } } })
end
post["Tizio Rossi"] = {
  { sender = "Caio Bianchi", subject = "Craft order #TWO222: 1x Flask", items = { [8846] = 10 }, body = twoBody(1) },
  { sender = "Caio Bianchi", subject = "Craft order #TWO222: 1x Flask", items = { [8846] = 10 }, body = twoBody(2) },
}
mailbox(tizio)
incoming = tizio.store:List("in")[1]
tizio.scan:OnReturnMail(2)
t("una sola rimandata: l'ordine resta aperto", incoming.status, "materials")
t("e la storia lo dice", incoming.history[#incoming.history].what, "Mail 2 sent back from the mailbox")

print(fails == 0 and "\nTUTTO OK" or ("\nFALLITI: " .. fails))
os.exit(fails == 0 and 0 or 1)
