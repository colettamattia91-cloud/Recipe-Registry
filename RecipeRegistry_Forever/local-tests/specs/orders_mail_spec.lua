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
        ScheduleTimer = function(_, fn) local timer = { fn = fn }; timers[#timers + 1] = timer; return timer end,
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
t("oggetto", subject, "Craft order efgh (1/2): 2x Flask of the Titans")
t("saluta per nome", body:match("^[^\n]*"), "Hi Tizio,")
t("dice cosa c'e' nella busta", body:find("In this mail (1 of 2): 60 Gromsblood.", 1, true) ~= nil, true)
t("dice cosa mette l'artigiano", body:find("From your side: Crystal Vial.", 1, true) ~= nil, true)
t("dice a chi rimandare", body:find("send the result to Caio Bianchi", 1, true) ~= nil, true)
local marker = Codec.Decode(body)
t("il marcatore si rilegge", marker and marker.kind .. " " .. marker.batch .. "/" .. marker.of, "mat 1/2")
t("entro 500 caratteri", #body <= 500, true)

subject, body = Compose.Build(order, { kind = "req", to = "Tizio Rossi" }, nil, nil, {}, NAMES)
t("richiesta sola: una busta, senza (n/N)", subject, "Craft order efgh: 2x Flask of the Titans")
t("i materiali seguiranno", body:find("I'll send the materials", 1, true) ~= nil, true)
t("e il marcatore lo dice", Codec.Decode(body).materials, "l")

local all = { id = "zz22", requester = "Caio Bianchi", lines = { { recipeKey = 13444, qty = 5 } },
  materials = {}, crafterSupplies = { [13463] = true, [13467] = true } }
subject, body = Compose.Build(all, { kind = "req", to = "Tizio Rossi" }, nil, nil, {}, NAMES)
t("tutto dell'artigiano: lo dice", body:find("You provide all the materials.", 1, true) ~= nil, true)
t("e il marcatore: niente materiali", Codec.Decode(body).materials, "n")

local two = { id = "ab34", requester = "Caio Bianchi",
  lines = { { recipeKey = 13510, qty = 1 }, { recipeKey = 13444, qty = 10 } }, materials = { [8846] = 30 }, crafterSupplies = {} }
subject = Compose.Build(two, { kind = "mat", to = "Tizio Rossi" }, 1, 1, { [8846] = 30 }, NAMES)
t("due ricette: l'oggetto le conta", subject, "Craft order ab34: 2 recipes")
subject, body = Compose.Build(order, { kind = "req", to = "Tizio Rossi" }, nil, nil, {}, {})
t("senza nomi: la chiave, non un errore", body:find("2x recipe 13510", 1, true) ~= nil, true)

-- ------------------------------------------------------------ borse e cassetta finte

local function fakeGame(bags)
  local game = {
    bags = bags, cursor = nil, attachments = {}, sent = {}, composeText = "",
    sendShowing = nil, money = 100000, price = 30, pending = false,
    known = { ["Tizio Rossi"] = true }, splitLands = true, mailResult = "MAIL_SEND_SUCCESS",
  }
  local api = {}
  function api.ReadBags()
    local slots, free = {}, {}
    for bag = 0, 1 do
      for slot = 1, 8 do
        local s = game.bags[bag] and game.bags[bag][slot]
        if s then
          if not s.locked then slots[#slots + 1] = { bag = bag, slot = slot, itemID = s.itemID, count = s.count } end
        else
          free[#free + 1] = { bag = bag, slot = slot }
        end
      end
    end
    return slots, free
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
  function api.Attach()
    if game.cursor then
      game.attachments[#game.attachments + 1] = game.cursor
      game.cursor = nil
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
      timers[#timers + 1] = { fn = function() Addon.MailSend:OnWaitEvent("MAIL_SUCCESS") end }
      timers[#timers + 1] = { fn = function()
        timers[#timers + 1] = { fn = function() Addon.MailSend:OnWaitEvent("MAIL_FAILED") end }
      end }
      return
    end
    local result = game.mailResult
    if result == "MAIL_SEND_SUCCESS" then
      for _, a in ipairs(game.attachments) do
        if a.bag then game.bags[a.bag][a.slot] = nil end
      end
      game.attachments = {}
      game.money = game.money - game.price
    end
    if result then
      timers[#timers + 1] = { fn = function() Addon.MailSend:OnWaitEvent(result) end }
      if result == "MAIL_SEND_SUCCESS" and game.bothEvents then
        -- il secondo evento, in ritardo di un giro
        timers[#timers + 1] = { fn = function()
          timers[#timers + 1] = { fn = function() Addon.MailSend:OnWaitEvent("MAIL_SUCCESS") end }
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
t("l'oggetto dice (2/2)", game.sent[2].subject, "Craft order " .. o.id .. " (2/2): 8x Major Mana Potion")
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

print("\n== richiesta sola, e partire all'apertura ==")
Store, Send, game = setup({ [0] = { stack(13463, 15) } })
o = Store:CreateOutgoing({ crafter = "Tizio Rossi", lines = { { recipeKey = 13444, qty = 5 } },
  materials = { [13463] = 15 }, requestOnly = true })
Addon.db.profile.orders.sendOnOpen = true
Send:OnMailShow()
fireTimers()
t("all'apertura parte da sola", #game.sent, 1)
t("ed e' la sola richiesta", next(game.sent[1].items), nil)
t("i materiali aspettano", o.status, "onhold")
t("la Dreamfoil e' ancora in borsa", game.bags[0][1].count, 15)
Store:ReleaseMaterials(o.key)
Addon.db.profile.orders.sendOnOpen = nil
Send:OnMailShow()
fireTimers()
t("senza l'opzione non parte da sola", #game.sent, 1)
progress = run(Send)
t("con il clic partono i materiali", #game.sent, 2)
t("e l'ordine e' spedito", o.status, "sent")

print(fails == 0 and "\nTUTTO OK" or ("\nFALLITI: " .. fails))
os.exit(fails == 0 and 0 or 1)
