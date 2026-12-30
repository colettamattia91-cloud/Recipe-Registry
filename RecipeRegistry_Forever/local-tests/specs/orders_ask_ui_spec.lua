-- Ask, la parte che si vede: il bottone sulle righe della Craft list, For
-- others, la finestrella di chi riceve una richiesta (UI/OrderAlert.lua).
--
-- I frame sono finti: tengono testo, visibilita', script e se sono accesi, e a
-- qualunque altro metodo rispondono niente. Non dice com'e' la finestra, dice
-- che il codice gira e che il bottone giusto fa la cosa giusta.

local fails = 0
local function t(label, got, want)
  local ok = (got == want)
  if not ok then fails = fails + 1 end
  print(string.format("%-4s %-60s %s", ok and "ok" or "FAIL", label, tostring(got)))
end

-- ------------------------------------------------------------ frame finti

local Widget = {}
local function widget(parent, kind)
  return setmetatable({ _parent = parent, _kind = kind, _shown = true, _enabled = true, _scripts = {} }, Widget)
end
local methods = {
  SetText = function(self, text) self._text = text == nil and "" or tostring(text) end,
  GetText = function(self) return self._text end,
  GetStringHeight = function() return 12 end, GetStringWidth = function(self) return #(self._text or "") * 6 end,
  Show = function(self)
    local was = self._shown
    self._shown = true
    if not was and self._scripts.OnShow then self._scripts.OnShow(self) end
  end,
  Hide = function(self)
    local was = self._shown
    self._shown = false
    if was and self._scripts.OnHide then self._scripts.OnHide(self) end
  end,
  IsShown = function(self) return self._shown end,
  IsVisible = function(self) return self._shown and (self._parent == nil or self._parent:IsVisible()) end,
  Enable = function(self) self._enabled = true end, Disable = function(self) self._enabled = false end,
  IsEnabled = function(self) return self._enabled end,
  SetScript = function(self, name, fn) self._scripts[name] = fn end,
  GetScript = function(self, name) return self._scripts[name] end,
  HookScript = function(self, name, fn)
    local old = self._scripts[name]
    self._scripts[name] = function(...) if old then old(...) end fn(...) end
  end,
  CreateFontString = function(self) return widget(self, "FontString") end,
  CreateTexture = function(self) return widget(self, "Texture") end,
  GetHighlightTexture = function(self) return widget(self, "Texture") end,
  GetParent = function(self) return self._parent end,
  GetFrameLevel = function() return 1 end, GetEffectiveScale = function() return 1 end,
  GetWidth = function() return 100 end, GetHeight = function() return 20 end,
  HasFocus = function() return false end, IsMouseOver = function() return false end,
  GetVerticalScroll = function() return 0 end, GetName = function() return nil end,
}
Widget.__index = function(_, key)
  if methods[key] then return methods[key] end
  -- i metodi cominciano con la maiuscola; un campo che non c'e' e' nil
  if type(key) == "string" and key:find("^%u%l") and not key:find("^ScrollBar") then return function() end end
  return nil
end
local function click(button) if button._enabled and button._scripts.OnClick then button._scripts.OnClick(button, "LeftButton") end end
local function hover(button) if button._scripts.OnEnter then button._scripts.OnEnter(button) end end

_G.UIParent = widget(nil, "Frame")
_G.CreateFrame = function(kind, _, parent) return widget(parent, kind) end
local tooltip = {}
_G.GameTooltip = widget(nil, "GameTooltip")
_G.GameTooltip.SetOwner = function() tooltip = {} end
_G.GameTooltip.AddLine = function(_, text) tooltip[#tooltip + 1] = tostring(text) end
_G.GameTooltip.AddDoubleLine = function(_, a, b) tooltip[#tooltip + 1] = tostring(a) .. "=" .. tostring(b) end
_G.UISpecialFrames = {}
-- I link in chat: chi si registra, e il clic su uno.
local linkHandlers = {}
_G.EventRegistry = { RegisterCallback = function(_, event, fn, owner)
  if event == "SetItemRef" then linkHandlers[owner] = fn end
end }
local function clickLink(text)
  local link = tostring(text):match("|H(.-)|h")
  for owner, fn in pairs(linkHandlers) do fn(owner, link, text, "LeftButton") end
  return link
end
_G.time, _G.GetTime = os.time, os.clock
_G.date = os.date
local combat = false
_G.InCombatLockdown = function() return combat end
local instance, raidGroup = nil, false
_G.IsInInstance = function() return instance ~= nil, instance or "none" end
_G.IsInRaid = function() return raidGroup end
local sounds = 0
_G.PlaySound = function() sounds = sounds + 1 end

-- ------------------------------------------------------------ l'addon

local CRUSADER, FIERY, FLASK, SHARD, HERB = -20034, -13898, 13510, 14344, 8846
local RECIPES = {
  [CRUSADER] = { label = "Enchant Weapon - Crusader", spellID = 20034, professionName = "Enchanting",
    directEnchant = true, reagents = { { itemID = SHARD, count = 4 } } },
  [FIERY] = { label = "Enchant Weapon - Fiery Weapon", spellID = 13898, professionName = "Enchanting",
    directEnchant = true, reagents = { { itemID = SHARD, count = 2 } } },
  [FLASK] = { label = "Flask of the Titans", spellID = 17635, createdItemID = FLASK, professionName = "Alchemy",
    reagents = { { itemID = HERB, count = 30 } } },
}
local zones, rosterAsked, whispered = {}, 0, {}
local bags, online, wire = {}, { ["Tizio Rossi"] = true, ["Caio Bianchi"] = true }, {}
_G.C_Item = { GetItemCount = function(id) return bags[id] or 0 end }
-- Gli oggetti di cui il client non ha ancora il nome.
local unknown = {}
_G.GetItemInfo = function(id)
  if unknown[id] then return nil end
  local name = ({ [SHARD] = "Large Brilliant Shard", [HERB] = "Gromsblood" })[id] or ("item" .. id)
  return name, nil, 1, nil, nil, nil, nil, nil, nil, 1, nil, nil, nil, 0
end

-- La finestrella si riduce dopo 30 secondi: quelli passano solo con halfMinute.
local timers, printed, handlers
local function fireTimers(halfMinute)
  for _ = 1, 20 do
    local due, long = timers, {}
    timers = long
    if #due == 0 then return end
    for _, timer in ipairs(due) do
      if timer.delay == 30 and not halfMinute then
        long[#long + 1] = timer
      elseif not timer.cancelled then
        timer.fn()
      end
    end
  end
end

local mailbox
local function addon(name)
  timers, printed, handlers, wire, mailbox = {}, {}, {}, {}, false
  linkHandlers, whispered = {}, {}
  local function module()
    return {
      RegisterEvent = function() end, UnregisterEvent = function() end,
      RegisterMessage = function(self, message, method)
        handlers[message] = handlers[message] or {}
        table.insert(handlers[message], function(...) self[method](self, message, ...) end)
      end,
      SendMessage = function(_, message, ...)
        for _, handler in ipairs(handlers[message] or {}) do handler(...) end
      end,
      ScheduleTimer = function(self, fn, delay)
        if type(fn) == "string" then local method = fn; fn = function() self[method](self) end end
        local timer = { fn = fn, delay = delay }
        timers[#timers + 1] = timer
        return timer
      end,
      ScheduleRepeatingTimer = function() return {} end,
      CancelTimer = function(_, timer) if timer then timer.cancelled = true end end,
    }
  end
  _G.RecipeRegistry = {
    NewModule = module, Print = function(_, text) printed[#printed + 1] = text end,
    Data = {
      GetPlayerKey = function() return name end,
      GetMemberKeyName = function(_, key) return key end,
      IsMemberOnline = function(_, key) return online[key] == true end,
      GetGuildMemberMeta = function(_, key) return zones[key] and { zone = zones[key] } or nil end,
      RequestGuildRosterRefresh = function() rosterAsked = rosterAsked + 1 return true end,
      GetRecipeCrafters = function() return { { memberKey = "Tizio Rossi", online = true } } end,
      GetRecipeDisplayInfo = function(_, key)
        local r = RECIPES[key]
        if not r then return nil end
        local copy = { recipeKey = key, numCreated = 1 }
        for k, v in pairs(r) do copy[k] = v end
        return copy
      end,
      EnsureRecipeReagents = function(_, info) return info end,
    },
    db = { profile = { orders = {}, shopping = {} } },
  }
  _G.RecipeRegistryOrdersDB = nil
  for _, file in ipairs({ "Core/Compat.lua", "Orders/ShoppingPlanner.lua", "Orders/ShoppingList.lua",
    "Orders/MailCodec.lua", "Orders/OrderStates.lua", "Orders/MailPlan.lua", "Orders/OrderStore.lua",
    "Orders/OrderAsk.lua", "Orders/MailCompose.lua", "Orders/MailSend.lua", "Orders/MailScan.lua",
    "Orders/Crafting.lua", "UI/Style.lua", "UI/CraftButton.lua", "UI/ShoppingListFrame.lua", "UI/OrdersFrame.lua",
    "UI/OrderHistory.lua", "UI/OrderAlert.lua", "UI/Tutorial.lua" }) do dofile(file) end
  local A = _G.RecipeRegistry
  A.ShoppingList:OnInitialize(); A.OrderStore:OnInitialize(); A.MailSend:OnInitialize(); A.Crafting:OnInitialize()
  A.MailSend.IsMailboxOpen = function() return mailbox end
  A.ChatBox.Whisper = function(who) whispered[#whispered + 1] = who return true end
  A.OrderAsk:SetApi({
    PlayerKey = function() return name end, MemberKey = function(n) return n end,
    Online = function(key) return online[key] == true end, InGuild = function() return true end,
    Send = function(to, payload) wire[#wire + 1] = { to = to, payload = payload } return true end,
    Chat = function() end, RecipeLink = function(key) return RECIPES[key].label end,
  })
  A.ShoppingListFrame:OnEnable(); A.OrdersFrame:OnEnable(); A.OrderAlert:OnEnable()
  return A
end

local function plain(text)
  return (tostring(text):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|H.-|h(.-)|h", "%1"))
end
local function press(row, button) row._scripts.OnMouseUp(row, button or "LeftButton") end
local function rowOf(A, index) return A.ShoppingListFrame.frame.recipeScroll.rows[index] end
local function has(text) return table.concat(tooltip, "\n"):find(text, 1, true) ~= nil end

-- ------------------------------------------------------------ chi ordina

print("== My list ==")
local A = addon("Caio Bianchi")
local SL, window = A.ShoppingList, A.ShoppingListFrame
SL:OrderFrom(CRUSADER, "Enchanting", "Tizio Rossi", 2)
SL:OrderFrom(FIERY, "Enchanting", "Tizio Rossi", 1)
SL:OrderFrom(FLASK, "Alchemy", "Tizio Rossi", 1)
window:Show("mine"); fireTimers()
t("un Request per tutti, oggetti e enchant", rowOf(A, 1).send:GetText(), "Request (3)")
t("su ognuna delle righe", rowOf(A, 2).send:GetText(), "Request (3)")
t("acceso senza materiali e senza cassetta", rowOf(A, 1).send:IsEnabled(), true)
t("anche sul flask", rowOf(A, 3).send:GetText() .. tostring(rowOf(A, 3).send:IsEnabled()), "Request (3)true")
hover(rowOf(A, 1).send)
t("il tooltip elenca cosa chiede", has("2x Enchant Weapon - Crusader") and has("1x Enchant Weapon - Fiery Weapon"), true)
click(rowOf(A, 1).send); fireTimers()
t("un messaggio solo", #wire, 1)
t("le righe aspettano", plain(rowOf(A, 1).status:GetText()), "Sending the request...")
t("il bottone lo dice", rowOf(A, 2).send:GetText() .. tostring(rowOf(A, 2).send:IsEnabled()), "Requestedfalse")
t("la quantita' e' ferma", rowOf(A, 1).plus:IsEnabled(), false)
t("anche quella del flask", rowOf(A, 3).plus:IsEnabled(), false)
t("l'ordine non e' anche una riga a parte", rowOf(A, 4) == nil or not rowOf(A, 4):IsShown(), true)
hover(rowOf(A, 1)); hover(rowOf(A, 1).remove); hover(rowOf(A, 1).send)

local order = A.OrderStore:List("out")[1]
A.OrderAsk:Receive("Tizio Rossi", { v = 1, k = "ack", f = "in", id = order.id, s = "ask" }); fireTimers()
t("letta", plain(rowOf(A, 1).status:GetText()), "Requested: no answer yet")
A.OrderAsk:Receive("Tizio Rossi", { v = 1, k = "tell", f = "in", id = order.id, s = "received" }); fireTimers()
t("accettata, con i materiali da prendere", plain(rowOf(A, 1).status:GetText()), "Accepted: 1 to get")
t("in chat lo dice", plain(printed[#printed]), "Tizio Rossi accepted: 4 crafts. Bring the materials: [Open craft list].")
window.frame:Hide()
clickLink(printed[#printed])
t("un clic sul link apre la lista", window.frame:IsShown() and window.tab, "mine")
clickLink(printed[#printed])
t("un altro non la chiude", window.frame:IsShown(), true)
clickLink("|Haddon:AltroAddon:others|h[x]|h"); clickLink("|Hitem:13446|h[x]|h"); clickLink("|Haddon:RecipeRegistry:boh|h[x]|h")
t("i link degli altri non ci riguardano", window.tab, "mine")
zones["Tizio Rossi"] = "Orgrimmar"
hover(rowOf(A, 1))
t("il tooltip dice dov'e'", has("Tizio Rossi is in Orgrimmar. Click to write to them."), true)
press(rowOf(A, 1))
t("un clic sulla riga gli scrive", whispered[1], "Tizio Rossi")
press(rowOf(A, 1), "RightButton")
t("il destro no", #whispered, 1)
zones = {}
t("con un suono", sounds, 1)
t("il bottone e' Given", rowOf(A, 1).send:GetText(), "Given")
bags[SHARD] = 10; mailbox = true
for _, reagent in ipairs(RECIPES[FLASK].reagents) do bags[reagent.itemID] = (bags[reagent.itemID] or 0) + reagent.count end
window:Refresh()
t("in borsa", plain(rowOf(A, 1).status:GetText()), "Accepted: bring materials")
t("alla cassetta si possono spedire", rowOf(A, 1).send:GetText(), "Send")
hover(rowOf(A, 1).send)
t("e il tooltip dice che valgono per tutte", has("the 3 rows you asked together"), true)
mailbox = false
window:Refresh()
click(rowOf(A, 2).send); fireTimers()
t("Given: le righe diventano l'ordine", plain(rowOf(A, 1).label:GetText()):find(
  "2x Enchant Weapon - Crusader, 1x Enchant Weapon - Fiery Weapon", 1, true), 1)
t("che aspetta l'artigiano", plain(rowOf(A, 1).status:GetText()), "Waiting for the crafter: meet to get it")
t("e si puo' chiudere a mano", rowOf(A, 1).actions[1]:GetText(), "Received")
hover(rowOf(A, 1))
t("senza zona dice solo che c'e'", has("Tizio Rossi is online. Click to write to them."), true)
press(rowOf(A, 1))
t("anche la riga di un ordine gli scrive", whispered[#whispered] .. #whispered, "Tizio Rossi2")
A.OrderAsk:Receive("Tizio Rossi", { v = 1, k = "tell", f = "in", id = order.id, s = "shipped" }); fireTimers()
t("fatto: esce dalla lista", rowOf(A, 1):IsShown(), false)
t("History", A.OrderHistory.Outcome(order), "Delivered")
window:Show("history"); fireTimers()

print("\n== ritirare, rifiutata, offline ==")
A = addon("Caio Bianchi"); SL, window = A.ShoppingList, A.ShoppingListFrame
SL:OrderFrom(CRUSADER, "Enchanting", "Tizio Rossi", 1)
window:Show("mine"); fireTimers()
t("una riga sola: Request", rowOf(A, 1).send:GetText(), "Request")
click(rowOf(A, 1).send); fireTimers()
click(rowOf(A, 1).remove); fireTimers()
t("la x ritira, la riga resta", rowOf(A, 1):IsShown() and rowOf(A, 1).send:GetText(), "Request")
click(rowOf(A, 1).send); fireTimers()
order = A.OrderStore:List("out", true)[1]
A.OrderAsk:Receive("Tizio Rossi", { v = 1, k = "tell", f = "in", id = order.id, s = "declined" }); fireTimers()
t("rifiutata", plain(rowOf(A, 1).status:GetText()), "Declined: ask someone else")
t("si puo' richiedere", rowOf(A, 1).send:GetText(), "Request")
t("History", A.OrderHistory.Outcome(order), "Declined by the crafter")
online["Tizio Rossi"] = false
window:Refresh()
t("offline: Send, come per posta", rowOf(A, 1).send:GetText(), "Send")
hover(rowOf(A, 1)); press(rowOf(A, 1))
t("offline lo dice, e il clic non apre niente", tostring(has("Tizio Rossi is offline.")) .. #whispered, "true0")
online["Tizio Rossi"] = true
click(rowOf(A, 1).remove); fireTimers()
t("libera, la x la toglie", #SL:GetEntries(), 0)

print("\n== un oggetto: Request, e alla cassetta Send ==")
bags = {}
SL:OrderFrom(FLASK, "Alchemy", "Tizio Rossi", 1); fireTimers()
t("lontano dalla cassetta: Request", rowOf(A, 1).send:GetText(), "Request")
mailbox = true; window:Refresh()
t("alla cassetta senza materiali: ancora Request", rowOf(A, 1).send:GetText(), "Request")
for _, reagent in ipairs(RECIPES[FLASK].reagents) do bags[reagent.itemID] = reagent.count end
window:Refresh()
t("con i materiali in borsa: Send", rowOf(A, 1).send:GetText() .. tostring(rowOf(A, 1).send:IsEnabled()), "Sendtrue")
mailbox = false; window:Refresh()
t("e lo stato dice tutti e due", plain(rowOf(A, 1).status:GetText()), "Ready: Request, or mail it")
hover(rowOf(A, 1)); hover(rowOf(A, 1).send)
click(rowOf(A, 1).send); fireTimers()
order = A.OrderStore:List("out", true)[1]
A.OrderAsk:Receive("Tizio Rossi", { v = 1, k = "tell", f = "in", id = order.id, s = "received" })
A.OrderAsk:Given(order.key); fireTimers()
t("dato: si aspetta, a mano o per posta", plain(rowOf(A, 1).status:GetText()), "Waiting for the crafter")
A.OrderAsk:Receive("Tizio Rossi", { v = 1, k = "tell", f = "in", id = order.id, s = "mailed" }); fireTimers()
t("spedito: lo dice", plain(rowOf(A, 1).status:GetText()), "Done: on its way by mail")
t("e anche in chat", plain(printed[#printed]), "Tizio Rossi finished 1x Flask of the Titans: it's on its way by mail.")
bags = {}

-- ------------------------------------------------------------ chi crafta

print("\n== la finestrella ==")
A = addon("Tizio Rossi"); sounds = 0
local Alert = A.OrderAlert
local function request(id, from, lines)
  return A.OrderAsk:Receive(from, { v = 1, k = "ask", f = "out", id = id, s = "ask",
    l = lines or { { CRUSADER, 2 }, { FIERY, 1 } }, m = { { SHARD, 10 } }, p = {} })
end
request("AAAA", "Caio Bianchi")
t("si apre", Alert.frame and Alert.frame:IsShown(), true)
t("con un suono", sounds, 1)
t("e una riga in chat", plain(printed[1]), "Caio Bianchi asks you for 3 crafts. Accept or decline it: [Open orders].")
local text = plain(Alert.frame.text:GetText())
t("dice chi e cosa", text:find("Caio Bianchi asks you for:\n   2x Enchant Weapon - Crusader\n   1x Enchant Weapon - Fiery Weapon", 1, true), 1)
t("e cosa porta", text:find("They bring: 10 Large Brilliant Shard", 1, true) ~= nil, true)
t("appena comparsa non prende clic", Alert.frame.accept:IsEnabled(), false)
fireTimers()
t("poi si'", Alert.frame.accept:IsEnabled(), true)
t("chiede al gioco dov'e', una volta", rosterAsked > 0, true)
zones["Caio Bianchi"] = "Ironforge"; Alert:Refresh()
t("saputo, lo scrive", plain(Alert.frame.text:GetText()):find("Caio Bianchi, in Ironforge, asks you for:", 1, true), 1)
t("senza suonare di nuovo", sounds, 1)
zones = {}; Alert:Refresh()
request("AAAA", "Caio Bianchi")
t("la stessa due volte non suona di nuovo", sounds .. "/" .. #printed, "1/1")
request("BBBB", "Sempronio Neri")
t("un'altra aspetta il suo turno", plain(Alert.frame.text:GetText()):find("Caio Bianchi", 1, true), 1)
t("e il conto lo dice", Alert.frame.count:GetText(), "2 waiting")
wire = {}
click(Alert.frame.accept)
t("Accept risponde", wire[1] and wire[1].payload.s, "received")
t("e passa alla prossima", plain(Alert.frame.text:GetText()):find("Sempronio Neri", 1, true), 1)
fireTimers()
click(Alert.frame.later); fireTimers()
t("Later la mette via", Alert.frame:IsShown(), false)
t("resta l'etichetta", Alert.tag:IsShown() and plain(Alert.tag:GetText()), "1 craft request")
t("ma resta da rispondere", A.OrderStore:PendingWork().kinds.answer, 1)
t("e il promemoria lo dice", plain(A.OrdersFrame.ReminderLines(A.OrderStore:PendingWork(), true)[1]):find("1 to accept or decline", 1, true) ~= nil, true)

print("\n== in combattimento, ritirata, spenta ==")
combat = true; sounds = 0
request("CCCC", "Caio Bianchi")
t("in combattimento niente finestra ne' suono", tostring(Alert.frame:IsShown()) .. sounds, "false0")
combat = false
Alert:OnPlaceChanged()
t("a fine combattimento si apre", Alert.frame:IsShown(), true)
t("e suona", sounds, 1)
combat = true
Alert:OnPlaceChanged()
t("comincia un combattimento: si toglie", Alert.frame:IsShown(), false)
combat = false
Alert:OnPlaceChanged()
t("dopo torna, ma senza suonare di nuovo", tostring(Alert.frame:IsShown()) .. sounds, "true1")
A.OrderAsk:Receive("Caio Bianchi", { v = 1, k = "tell", f = "out", id = "CCCC", s = "withdrawn" }); fireTimers()
t("ritirata: si chiude da sola", Alert.frame:IsShown(), false)
t("e lo dice", plain(printed[#printed]), "Caio Bianchi took back the request for 3 crafts.")
A.db.profile.orders.askPopup = false
local before = #printed
request("DDDD", "Caio Bianchi", { { CRUSADER, 1 } })
t("spenta: niente finestra", Alert.frame:IsShown(), false)
t("ma la riga in chat c'e'", plain(printed[before + 1]),
  "Caio Bianchi asks you for 1x Enchant Weapon - Crusader. Accept or decline it: [Open orders].")
if A.ShoppingListFrame.frame then A.ShoppingListFrame.frame:Hide() end
clickLink(printed[before + 1])
t("e il link apre For others", A.ShoppingListFrame.frame:IsShown() and A.ShoppingListFrame.tab, "others")

print("\n== in dungeon, in raid ==")
A = addon("Tizio Rossi"); Alert = A.OrderAlert
for id, kind in pairs({ HHHH = "party", JJJJ = "raid", KKKK = "pvp", MMMM = "arena", NNNN = "scenario" }) do
  instance, sounds, before = kind, 0, #printed
  request(id, "Caio Bianchi", { { CRUSADER, 1 } }); fireTimers()
  t(kind .. ": niente finestra ne' suono", tostring(Alert.frame ~= nil and Alert.frame:IsShown()) .. sounds, "false0")
  t(kind .. ": la riga in chat si'", #printed, before + 1)
end
instance = nil
Alert:OnEnteringWorld(nil, false, false); fireTimers()
t("uscito, si apre", Alert.frame and Alert.frame:IsShown(), true)
t("con un suono solo", sounds, 1)
instance = "party"
Alert:OnEnteringWorld(nil, false, false); fireTimers()
t("si entra con la finestra aperta: si toglie", Alert.frame and Alert.frame:IsShown(), false)
instance, raidGroup = nil, true
Alert:OnPlaceChanged(); fireTimers()
t("in un gruppo da raid, anche fuori: niente", Alert.frame and Alert.frame:IsShown(), false)
raidGroup = false
Alert:OnPlaceChanged(); fireTimers()
t("sciolto il raid torna", Alert.frame and Alert.frame:IsShown(), true)
t("nessuna messa via per sbaglio, e tutte insieme",
  plain(Alert.frame.text:GetText()):find("asks you for:\n   5x Enchant Weapon - Crusader\n", 1, true) ~= nil, true)
t("sono di uno solo", Alert.frame.count:GetText(), "")

print("\n== tre richieste dalla stessa persona, e nessuno risponde ==")
A = addon("Tizio Rossi"); Alert = A.OrderAlert; sounds = 0
request("AAAA", "Caio Bianchi", { { CRUSADER, 1 } }); fireTimers()
request("BBBB", "Caio Bianchi", { { FIERY, 1 } })
t("la seconda si aggiunge", plain(Alert.frame.text:GetText()):find(
  "asks you for:\n   1x Enchant Weapon - Crusader\n   1x Enchant Weapon - Fiery Weapon\n", 1, true) ~= nil, true)
t("i materiali si sommano", plain(Alert.frame.text:GetText()):find("They bring: 20 Large", 1, true) ~= nil, true)
t("Accept ora vale per due: si ferma un attimo", Alert.frame.accept:IsEnabled(), false)
fireTimers()
request("CCCC", "Sempronio Neri", { { CRUSADER, 1 } }); fireTimers()
t("un suono solo", sounds, 1)
t("due persone", Alert.frame.count:GetText(), "2 waiting")
fireTimers(true)
t("mezzo minuto a testa, poi si riduce", Alert.frame:IsShown(), false)
t("all'etichetta, con tutte e tre", Alert.tag:IsShown() and plain(Alert.tag:GetText()), "3 craft requests")
combat = true; Alert:OnPlaceChanged()
t("in combattimento l'etichetta resta", Alert.tag:IsShown(), true)
combat = false; Alert:OnPlaceChanged()
instance = "party"; Alert:OnEnteringWorld(nil, false, false); fireTimers()
t("in dungeon no", Alert.tag:IsShown(), false)
instance = nil; Alert:OnEnteringWorld(nil, false, false); fireTimers()
t("uscito, torna lei e non la finestra", tostring(Alert.tag:IsShown()) .. tostring(Alert.frame:IsShown()), "truefalse")
Alert.tag._scripts.OnClick(Alert.tag, "RightButton")
t("il destro la toglie", Alert.tag:IsShown(), false)
request("DDDD", "Caio Bianchi", { { CRUSADER, 1 } }); fireTimers()
t("una richiesta nuova apre la finestra", Alert.frame:IsShown(), true)
fireTimers(true)
t("e poi l'etichetta le conta tutte", Alert.tag:IsShown() and plain(Alert.tag:GetText()), "4 craft requests")
sounds, wire = 0, {}
click(Alert.tag)
t("un clic la riapre, senza suono", tostring(Alert.frame:IsShown()) .. sounds, "true0")
t("l'etichetta lascia il posto", Alert.tag:IsShown(), false)
fireTimers()
click(Alert.frame.accept)
local answers = 0
for _, message in ipairs(wire) do if message.payload.s == "received" then answers = answers + 1 end end
t("Accept risponde a tutte e tre le sue", answers, 3)
t("con una riga in chat", plain(printed[#printed]):find("Accepted 3 crafts for Caio Bianchi.", 1, true), 1)
t("e passa all'altro", plain(Alert.frame.text:GetText()):find("Sempronio Neri", 1, true), 1)
fireTimers(); click(Alert.frame.decline); fireTimers()
t("risposto a tutti: ne' finestra ne' etichetta", tostring(Alert.frame:IsShown()) .. tostring(Alert.tag:IsShown()), "falsefalse")
request("EEEE", "Caio Bianchi", { { CRUSADER, 1 } }); fireTimers(true)
A.OrderAsk:Receive("Caio Bianchi", { v = 1, k = "tell", f = "out", id = "EEEE", s = "withdrawn" }); fireTimers()
t("ritirata: se ne va anche l'etichetta", Alert.tag:IsShown(), false)

print("\n== un oggetto che il client non conosce ancora ==")
A = addon("Tizio Rossi"); Alert = A.OrderAlert; sounds = 0
unknown[SHARD] = true
request("FFFF", "Caio Bianchi", { { CRUSADER, 1 } })
t("aspetta il nome", tostring(Alert.frame ~= nil and Alert.frame:IsShown()) .. #printed, "false0")
unknown[SHARD] = nil
fireTimers()
t("arrivato, si apre", Alert.frame and Alert.frame:IsShown(), true)
t("col nome, non col numero", plain(Alert.frame and Alert.frame.text:GetText()):find("They bring: 10 Large Brilliant Shard", 1, true) ~= nil, true)
unknown[FLASK] = true
request("GGGG", "Sempronio Neri", { { FLASK, 1 } }); fireTimers()
t("se non arriva mai, la riga in chat esce lo stesso", #printed, 2)
unknown = {}

print("\n== For others ==")
A = addon("Tizio Rossi")
request("EEEE", "Caio Bianchi"); fireTimers()
A.ShoppingListFrame:Show("others"); fireTimers()
local row = A.OrdersFrame.frame.rows[1]
t("Accept e Decline sulla riga", row.buttons[1]:GetText() .. "/" .. row.buttons[2]:GetText(), "Accept/Decline")
t("e cosa porta", plain(row.status:GetText()):find("Waiting for your answer: they bring 10 Large Brilliant Shard", 1, true), 1)
zones["Caio Bianchi"] = "Ironforge"
A.OrdersFrame:Refresh()
t("e dov'e'", plain(row.title:GetText()):find("Caio Bianchi in Ironforge", 1, true), 1)
hover(row)
t("anche nel tooltip", has("Caio Bianchi is in Ironforge. Click to write to them."), true)
press(row)
t("un clic gli scrive", whispered[1], "Caio Bianchi")
click(row.buttons[1]); fireTimers()
t("accettata da qui la finestrella si chiude", A.OrderAlert.frame:IsShown(), false)
bags = { [SHARD] = 4 }
A.OrdersFrame:Refresh()
t("aspetta i materiali che mancano", plain(row.status:GetText()):find("Accepted, waiting for 6 Large Brilliant Shard", 1, true), 1)
bags = { [SHARD] = 10 }
A.OrdersFrame:Refresh()
t("passati nello scambio, lo vede dalle borse", plain(row.status:GetText()):find("Accepted: the materials are in your bags", 1, true), 1)
t("e il Craft e' sulla riga", row.craft:IsShown(), true)

-- ------------------------------------------------------------ i fumetti degli ordini

print("\n== i fumetti, con le finestre vere ==")
local function tips(A)
  A.db.global = {}
  A.Tutorial:OnEnable()
  return A.Tutorial
end
local function tip(T) return T.bubble and T.bubble:IsShown() and T.current or nil end
bags, mailbox = {}, false
A = addon("Caio Bianchi"); SL, window = A.ShoppingList, A.ShoppingListFrame
local T = tips(A)
SL:OrderFrom(CRUSADER, "Enchanting", "Tizio Rossi", 1)
window:Show("mine"); fireTimers()
t("con una riga da chiedere: Request", tip(T), "request")
t("un fumetto da solo si chiude con Got it", T.bubble.next:GetText() .. tostring(T.bubble.skip:IsShown()), "Got itfalse")
click(rowOf(A, 1).send); fireTimers()
t("fatto il Request, non serve piu'", tip(T), nil)
t("e non torna", T:Seen("request"), true)
SL:OrderFrom(FLASK, "Alchemy", "Tizio Rossi", 1)
for _, reagent in ipairs(RECIPES[FLASK].reagents) do bags[reagent.itemID] = reagent.count end
window:Refresh(); fireTimers()
t("lontano dalla cassetta niente Send", tip(T), nil)
mailbox = true; window:Refresh(); fireTimers()
t("alla cassetta con i materiali: Send", tip(T), "send")
T:OnCombatStart()
t("in combattimento sparisce", tip(T), nil)
window:Refresh(); fireTimers()
t("e resta via", tip(T), nil)
T:OnCombatEnd(); fireTimers()
t("dopo torna", tip(T), "send")
click(T.bubble.next); fireTimers()
t("Got it: visto", tostring(tip(T)) .. tostring(T:Seen("send")), "niltrue")
mailbox, bags = false, {}

A = addon("Tizio Rossi"); window = A.ShoppingListFrame
T = tips(A)
request("TIP1", "Caio Bianchi"); fireTimers()
t("la richiesta da sola non apre la Craft list", window.frame == nil or not window.frame:IsShown(), true)
click(A.OrderAlert.frame.accept); fireTimers()
t("accettata la prima, si apre For others", window.frame:IsShown() and window.tab, "others")
t("col fumetto sul suo Craft", tip(T), "craft")
window:SetTab("mine"); fireTimers()
t("da un'altra scheda, indica la scheda", tip(T), "craft")
click(T.bubble.next); fireTimers()
t("visto", tip(T), nil)
window.frame:Hide()
request("TIP2", "Caio Bianchi"); fireTimers()
click(A.OrderAlert.frame.accept); fireTimers()
t("dalla seconda in poi la finestra non si apre da sola", window.frame:IsShown(), false)

print(fails == 0 and "\nTUTTO OK" or ("\nFALLITI: " .. fails))
os.exit(fails == 0 and 0 or 1)
