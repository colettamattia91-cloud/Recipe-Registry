-- La lista della spesa: il conto (ShoppingPlanner) e il modulo che lo porta nel
-- gioco (ShoppingList).
--
-- Il conto e' puro e si prova per quello che e'. Il modulo parla con tre addon
-- che non sono nostri -- Syndicator, TSM, Auctionator -- e qui ognuno e' finto
-- con la forma letta dalle loro sorgenti installate il 20/12 (Syndicator 295,
-- TSM 4.15.14, Auctionator 360): se una di quelle forme cambia, e' qui che si
-- corregge.

local fails = 0
local function t(label, got, want)
  local ok = (got == want)
  if not ok then fails = fails + 1 end
  print(string.format("%-4s %-60s %s", ok and "ok" or "FAIL", label, tostring(got)))
end

-- ------------------------------------------------------------ l'addon finto

local sent
local function freshAddon()
  sent = {}
  _G.RecipeRegistry = {
    NewModule = function(_, name)
      local m = {
        RegisterEvent = function() end,
        RegisterMessage = function() end,
        SendMessage = function(_, message, reason) sent[#sent + 1] = { message = message, reason = reason } end,
        ScheduleTimer = function(_, fn) fn() return {} end,
        CancelTimer = function() end,
      }
      return m
    end,
    db = { profile = { shopping = { openAtAuction = true, tooltipCounts = true } } },
  }
  _G.time = os.time
  _G.RecipeRegistryOrdersDB = nil
  _G.Syndicator, _G.TSM_API, _G.Auctionator = nil, nil, nil
  _G.C_Item, _G.C_TradeSkillUI, _G.AuctionHouseFrame = nil, nil, nil
  _G.ContinuableContainer, _G.Item = nil, nil
end

-- Le ricette del registro finto. 17635 e 3928 condividono il Dreamfoil.
local RECIPES = {
  [13510] = { label = "Flask of the Titans", createdItemID = 13510, numCreated = 1,
    reagents = { { itemID = 8846, count = 30 }, { itemID = 13423, count = 10 }, { itemID = 8925, count = 1 } } },
  [13444] = { label = "Major Mana Potion", createdItemID = 13444, numCreated = 1,
    reagents = { { itemID = 13463, count = 3 }, { itemID = 13467, count = 2 }, { itemID = 8925, count = 1 } } },
  [13446] = { label = "Major Healing Potion", createdItemID = 13446, numCreated = 1,
    reagents = { { itemID = 13464, count = 2 }, { itemID = 13465, count = 1 }, { itemID = 8925, count = 1 } } },
}
-- spell -> chiave del registro, come nei metadati
local SPELLS = { [17635] = 13510, [17580] = 13444, [17556] = 13446, [99999] = nil }

local ITEMS = {
  [8846] = { "Gromsblood", 1 }, [13423] = { "Stonescale Oil", 1 }, [8925] = { "Crystal Vial", 1 },
  [13463] = { "Dreamfoil", 1 }, [13467] = { "Icecap", 1 }, [13464] = { "Golden Sansam", 1 },
  [13465] = { "Mountain Silversage", 1 }, [99001] = { "Bound Shard", 2, 1 },
}

local function installGame(own)
  _G.RecipeRegistry.Data = {
    GetRecipeDisplayInfo = function(_, key)
      local r = RECIPES[key]
      if not r then return nil end
      return { recipeKey = key, label = r.label, createdItemID = r.createdItemID, numCreated = r.numCreated,
        reagents = r.reagents }
    end,
    EnsureRecipeReagents = function(_, info) return info end,
  }
  _G.RecipeRegistry.RecipeMetadata = {
    GetRecipeInfo = function(_, key)
      local spell = -key
      if SPELLS[spell] then return { createdItemId = SPELLS[spell] } end
      if spell == 12345 then return { createdItemId = nil } end   -- un incantamento: niente oggetto
      return nil
    end,
  }
  _G.RecipeRegistry.Market = {
    GetMaterialCost = function(_, id)
      if id == 8925 then return 20, "Vendor" end
      if id == 13423 then return 300, "TSM:vendorbuy" end
      if id == 13463 then return 5000, "TSM:DBMarket" end
      return nil
    end,
  }
  _G.GetItemInfo = function(id)
    local item = ITEMS[id]
    if not item then return nil end
    -- name, link, quality, ..., icon (10), ..., bindType (14)
    return item[1], "|Hitem:" .. id .. "|h[" .. item[1] .. "]|h", item[2], nil, nil, nil, nil, nil, nil,
      "icon" .. id, nil, nil, nil, item[3] or 0
  end
  own = own or {}
  -- own: quello che il personaggio ha in borsa; la banca e' vuota.
  _G.C_Item = { GetItemCount = function(id) return own[id] or 0 end }
  _G.UnitName = function() return "Kaedros" end
  _G.GetNormalizedRealmName = function() return "CamWoWEU4" end
end

local function loadModules()
  dofile("Core/Compat.lua")
  dofile("Orders/ShoppingPlanner.lua")
  dofile("Orders/ShoppingList.lua")
  local SL = _G.RecipeRegistry.ShoppingList
  SL:OnInitialize()
  return SL, _G.RecipeRegistry.ShoppingPlanner
end

local function byId(materials)
  local out = {}
  for _, m in ipairs(materials) do out[m.itemID] = m end
  return out
end

-- ------------------------------------------------------------ il conto

freshAddon()
installGame()
local SL, Planner = loadModules()

print("== il conto: ricette per craft, materiali sommati ==")
local entries = {
  { recipeKey = 13444, qty = 10 },
  { recipeKey = 13446, qty = 5 },
  { recipeKey = 77777, qty = 2 },     -- il registro non la conosce
  { recipeKey = 13510, qty = 0 },     -- zero craft: non conta, e non e' "sconosciuta"
}
local materials, unresolved = Planner.Aggregate(entries, function(e) return RECIPES[e.recipeKey] end)
local m = byId(materials)
t("Dreamfoil: 3 x 10 craft", m[13463] and m[13463].need, 30)
t("Crystal Vial: 1 x 10 + 1 x 5", m[8925] and m[8925].need, 15)
t("Crystal Vial: due ricette lo usano", m[8925] and #m[8925].uses, 2)
t("niente Gromsblood per una ricetta a zero", m[8846], nil)
t("la sconosciuta si dice, non si conta zero", #unresolved, 1)
t("ordine di prima comparsa", materials[1].itemID, 13463)

print("\n== l'inventario: borsa, banca, alt, e quanto manca ==")
Planner.ApplyInventory(materials, {
  bags = function(id) return ({ [13463] = 12, [8925] = 40 })[id] or 0 end,
  bank = function(id) return ({ [13463] = 5 })[id] or 0 end,
  alts = function(id) return ({ [13463] = 10 })[id] or 0 end,
})
t("Dreamfoil: la banca si vede", m[13463].bank, 5)
t("e gli alt", m[13463].alts, 10)
t("ma conta solo la borsa: 30 - 12", m[13463].missing, 18)
t("da comprare: 18 - 5 in banca - 10 sugli alt", m[13463].buy, 3)
t("Crystal Vial: ne hai piu' del necessario", m[8925].missing, 0)
t("e niente da comprare", m[8925].buy, 0)
Planner.ApplyInventory(materials, { bags = function() return 0 end })
t("senza fonte per gli alt: alts e' nil, non zero", m[13463].alts, nil)
t("e senza banca: nil", m[13463].bank, nil)

print("\n== i materiali per ricetta ==")
local groupRecipes = {
  [1] = { reagents = { { itemID = 14256, count = 4 }, { itemID = 14047, count = 5 } } },
  [2] = { reagents = { { itemID = 2592, count = 2 }, { itemID = 14047, count = 3 }, { itemID = 2592, count = 1 } } },
}
local function groupResolve(e) return groupRecipes[e.recipeKey] end
local groups = Planner.GroupByRecipe({ { recipeKey = 1, qty = 2 }, { recipeKey = 2, qty = 1 },
  { recipeKey = 99, qty = 1 }, { recipeKey = 1, qty = 0 } }, groupResolve, {
  bags = function(id) return ({ [14047] = 12, [14256] = 3 })[id] or 0 end,
  bank = function(id) return ({ [14047] = 2, [2592] = 1 })[id] or 0 end,
})
t("due gruppi: la sconosciuta e quella a zero no", #groups, 2)
local g1, g2 = groups[1], groups[2]
t("prima ricetta, prima la borsa: 3 di 8", g1.materials[1].have, 3)
t("ne mancano 5", g1.materials[1].missing, 5)
t("in banca niente: zero, non nil", g1.materials[1].bank, 0)
t("senza fonte per gli alt: nil", g1.materials[1].alts, nil)
t("la stoffa: 10 dalla borsa", g1.materials[2].have, 10)
t("la prima non e' coperta", g1.covered, false)
t("seconda: lo stesso oggetto due volte e' una riga", #g2.materials, 2)
t("da 3", g2.materials[1].need, 3)
t("in banca ce n'e' 1", g2.materials[1].bank, 1)
t("la stoffa: alla seconda resta la borsa avanzata, 2", g2.materials[2].have, 2)
t("ne manca 1", g2.materials[2].missing, 1)
t("e la banca la copre", g2.materials[2].bank, 1)
t("quindi non si compra", g2.materials[2].buy, 0)
t("la prima ne compra 5: la banca e' vuota", g1.materials[1].buy, 5)
local full = Planner.GroupByRecipe({ { recipeKey = 1, qty = 1 } }, groupResolve, {
  bags = function() return 99 end,
  alts = function() return 5 end,
})
t("tutto in borsa: coperta", full[1].covered, true)
t("e agli alt non si chiede niente", full[1].materials[1].alts, 0)
-- Quello che mette l'artigiano: nel gruppo, a parte, senza toccare la borsa.
local withSupplied = Planner.GroupByRecipe({ { recipeKey = 3, qty = 2 }, { recipeKey = 4, qty = 1 } }, function(e)
  if e.recipeKey == 3 then
    return { reagents = { { itemID = 14047, count = 1 } },
      supplied = { { itemID = 8925, count = 2 }, { itemID = 8925, count = 1 } } }
  end
  return { reagents = {}, supplied = { { itemID = 99001, count = 1 } } }
end, { bags = function() return 0 end })
t("quello dell'artigiano sta nel gruppo, una riga per oggetto", #withSupplied[1].supplied, 1)
t("sommato sui craft: (2+1) x 2", withSupplied[1].supplied[1].need, 6)
t("e la borsa non lo copre", withSupplied[1].supplied[1].have, nil)
t("i miei restano a parte", #withSupplied[1].materials, 1)
t("una ricetta dove l'artigiano mette tutto fa gruppo lo stesso", #withSupplied, 2)
t("e non le manca niente", withSupplied[2].covered, true)
t("e manca tutto", m[13463].missing, 30)

print("\n== la stringa per TSM ==")
Planner.ApplyInventory(materials, {
  bags = function(id) return ({ [13463] = 2, [8925] = 15 })[id] or 0 end,
})
local tsm = Planner.TSMString(materials, function(x) return x.itemID ~= 13467 end)
t("solo quello che manca e si cerca", tsm, "i:13463/x28;i:13464/x10;i:13465/x5")
-- Quello in banca o sugli alt non si cerca: si va a prenderlo (l'utente, 26/12).
Planner.ApplyInventory(materials, {
  bags = function(id) return ({ [13463] = 2, [8925] = 15 })[id] or 0 end,
  bank = function(id) return ({ [13463] = 20, [13464] = 10 })[id] or 0 end,
  alts = function(id) return ({ [13463] = 3 })[id] or 0 end,
})
t("con banca e alt: solo il resto, e chi e' coperto sparisce",
  Planner.TSMString(materials, function(x) return x.itemID ~= 13467 end), "i:13463/x5;i:13465/x5")
t("il costo pure: 5 x 100",
  (Planner.MissingCost(materials, function(x) return x.itemID == 13463 and 100 or nil end)), 500)
Planner.ApplyInventory(materials, {
  bags = function(id) return ({ [13463] = 2, [8925] = 15 })[id] or 0 end,
})

print("\n== i termini per Auctionator ==")
local names = { [13463] = "Dreamfoil", [13464] = "Golden Sansam", [13465] = "Bad;Name" }
local terms, skipped = Planner.AuctionatorTerms(materials, function(id) return names[id] end,
  function(x) return x.itemID ~= 13467 end)
t("due termini", #terms, 2)
t("per nome", terms[1].searchString, "Dreamfoil")
t("esatti", terms[1].isExact, true)
t("con la quantita' che manca", terms[1].quantity, 28)
t("un nome con ';' si salta, non rompe la ricerca", #skipped, 1)

print("\n== il costo di quello che manca ==")
local total, unpriced = Planner.MissingCost(materials, function(x) return x.itemID == 13463 and 100 or nil end)
t("Dreamfoil 28 x 100", total, 2800)
t("gli altri tre senza prezzo", unpriced, 3)

-- ------------------------------------------------------------ la memoria

print("\n== la lista salvata: si pulisce al caricamento ==")
freshAddon()
installGame()
_G.RecipeRegistryOrdersDB = { list = {
  { recipeKey = 13444, qty = 3, profession = "Alchemy" },
  { recipeKey = 0, qty = 1 },
  { recipeKey = 13446, qty = 0 },
  { recipeKey = "x", qty = 2 },
  "spazzatura",
  { recipeKey = 13510, qty = 100000 },
} }
SL = loadModules()
t("restano le voci valide", #SL:GetEntries(), 2)
t("con un tetto ai craft", SL:GetEntries()[2].qty, 9999)
t("versione dello schema", _G.RecipeRegistryOrdersDB.schemaVersion, 1)

print("\n== aggiungere, cambiare, togliere ==")
freshAddon()
installGame()
SL = loadModules()
SL:Add(13444)
SL:Add(13444, 4)
t("la stessa ricetta si somma", SL:GetEntries()[1].qty, 5)
t("e avvisa chi mostra la lista", sent[#sent].message, "RR_SHOPPING_LIST_CHANGED")
SL:Add(13444, 1, "Alchemy")
t("con il mestiere e senza: una voce sola", #SL:GetEntries(), 1)
t("che si prende il mestiere", SL:GetEntries()[1].profession, "Alchemy")
SL:Add(13444, 2, "Mining")
t("un altro mestiere: un'altra voce", #SL:GetEntries(), 2)
t("CountCrafts somma le due", SL:CountCrafts(13444), 8)
SL:SetQuantity(SL:GetEntries()[2], 0)
t("zero craft toglie la voce", #SL:GetEntries(), 1)
SL:Clear()
t("svuotata", #SL:GetEntries(), 0)
t("una chiave assurda non entra", SL:Add(0), nil)

print("\n== le borse divise fra le righe, in ordine di lista ==")
local alloc = Planner.AllocateBags({ { uses = { [1] = 5 } }, { uses = { [1] = 5, [2] = 1 } }, { uses = { [2] = 1 } } },
  function(id) return ({ [1] = 7, [2] = 1 })[id] end)
t("la prima riga prende per prima", alloc[1].ready, true)
t("alla seconda ne mancano 3", alloc[2].missing[1], 3)
t("e non prende niente", alloc[2].ready, false)
t("cosi' alla terza basta quello che resta", alloc[3].ready, true)

print("\n== chi fa la riga ==")
local ME = "Kaedros-CamWoWEU4"
local CRAFTERS = {
  [13444] = { { memberKey = ME }, { memberKey = "Tizio Rossi", online = true } },
  [13510] = { { memberKey = "Tizio Rossi" } },
}
local function installCrafters()
  local d = _G.RecipeRegistry.Data
  d.GetPlayerKey = function() return ME end
  d.GetRecipeCrafters = function(_, key) return CRAFTERS[key] or {} end
end
freshAddon()
installGame()
installCrafters()
SL = loadModules()
local mine = SL:Add(13444, 2)
t("una ricetta che conosco: la riga e' mia", mine.crafter, ME)
t("e si fa qui", SL:CrafterKind(mine), "me")
local open = SL:Add(13510, 1)
t("una che non conosco: senza artigiano", open.crafter, nil)
t("ancora da decidere", SL:CrafterKind(open), "none")
local entry, how = SL:OrderFrom(13510, "Alchemy", "Tizio Rossi")
t("Order su una riga senza artigiano: diventa sua", how, "assigned")
t("la stessa riga", entry == open, true)
t("e il mestiere arriva", open.profession, "Alchemy")
t("e' di un compagno", SL:CrafterKind(open), "guild")
entry, how = SL:OrderFrom(13510, "Alchemy", "Tizio Rossi")
t("di nuovo: un craft in piu'", how, "more")
t("2 craft", open.qty, 2)
entry, how = SL:OrderFrom(13444, nil, "Tizio Rossi")
t("una ricetta mia ordinata a un altro: una riga nuova", how, "new")
t("da 1", entry.qty, 1)
t("le righe sono tre", #SL:GetEntries(), 3)
local kept = SL:SetCrafter(entry, ME)
t("la riga passa a me: si unisce alla mia", kept == mine, true)
t("3 craft", mine.qty, 3)
t("e le righe tornano due", #SL:GetEntries(), 2)
t("senza artigiano si puo' tornare", SL:SetCrafter(open, nil).crafter, nil)
SL:SetCrafter(open, "Tizio Rossi")
SL:SetDelivery(open, "Tizia Verdi")
SL:SetReagentSource(open, 8925, "crafter")
t("la consegna: a chi va", open.recipient, "Tizia Verdi")
t("e cosa mette l'artigiano", open.supply and open.supply[8925], true)
SL:SetDelivery(open, "Tizia Verdi", true)
t("di persona: a nessun alt", open.recipient, nil)
t("e lo dice", open.trade, true)
t("la consegna non tocca chi mette cosa", open.supply and open.supply[8925], true)
SL:SetDelivery(open, "Tizia Verdi")
t("di nuovo per posta", open.trade, nil)
t("OrderFrom senza artigiano: niente", SL:OrderFrom(13510, nil, nil), nil)
-- "+ List" accanto al mio nome: OrderFrom con me, e Maiuscole+clic cinque.
local self5, selfHow = SL:OrderFrom(13444, nil, ME, 5)
t("+ List su una ricetta che ho gia' in lista: la mia riga sale", selfHow, "more")
t("la stessa riga", self5 == mine, true)
t("di 5: 8 craft", mine.qty, 8)
SL:SetQuantity(mine, 3)
local fresh, freshHow = SL:OrderFrom(13446, nil, ME, 5)
t("+ List su una ricetta nuova: riga nuova", freshHow, "new")
t("da 5", fresh.qty, 5)
t("ed e' mia", SL:CrafterKind(fresh), "me")
SL:Remove(fresh)
t("zero craft: niente", SL:OrderFrom(13446, nil, ME, 0), nil)
t("le righe restano due", #SL:GetEntries(), 2)

print("\n== le righe pronte ==")
-- In borsa, senza banca: quello che parte e quello con cui si crafta.
local bags = { [8846] = 60, [13423] = 20, [13463] = 9, [13467] = 6, [8925] = 3 }
_G.C_Item.GetItemCount = function(id) return bags[id] or 0 end
local states = SL:RowStates()
t("la mia riga: pronta da craftare", states[1].ready, true)
t("quella di Tizio: pronta da spedire", states[2].ready, true)
local plan = states[2].plan
t("il vial lo mette Tizio", plan.supplies[8925], true)
t("e non parte", plan.send[8925], nil)
t("il Gromsblood si', 30 x 2", plan.send[8846], 60)
t("per posta", plan.mode, "mail")
t("a Tizia", plan.recipient, "Tizia Verdi")
local ready = SL:ReadyOrderRows()
t("una riga pronta per un compagno", #ready, 1)
t("con l'artigiano", ready[1] and ready[1].crafter, "Tizio Rossi")
t("e la sua riga, per toglierla quando parte", ready[1] and ready[1].entry == open, true)
local need = byId(SL:GetMaterials())
t("la spesa non conta il vial di Tizio", need[8925] and need[8925].need, 3)
-- La colonna By: chi mette un materiale, dalla tabella per ricetta.
local tizio
for _, g in ipairs(SL:GetMaterialGroups()) do
  if g.entry == open then tizio = g end
end
t("nel gruppo di Tizio il vial e' fra quelli che mette lui", tizio and tizio.supplied[1] and tizio.supplied[1].itemID, 8925)
local vialMine = false
for _, x in ipairs(tizio and tizio.materials or {}) do
  if x.itemID == 8925 then vialMine = true end
end
t("e non fra i miei", vialMine, false)
local toggled, who = SL:ToggleSupply(open, 8925)
t("By: il vial passa a me", who, "me")
t("si e' fatto", toggled, true)
t("la riga non lo segna piu'", open.supply, nil)
t("e la spesa lo conta: 3 miei + 2 di Tizio", byId(SL:GetMaterials())[8925].need, 5)
toggled, who = SL:ToggleSupply(open, 8925)
t("e torna a Tizio", who, "crafter")
t("segnato di nuovo", open.supply and open.supply[8925], true)
toggled, who = SL:ToggleSupply(open, 99001)
t("un vincolato non si cambia", who, "bound")
toggled, who = SL:ToggleSupply(mine, 8925)
t("una riga mia non ha By", who, "not-guild")
t("DescribeItem: il nome", SL:DescribeItem(8925).name, "Crystal Vial")
t("e il vincolo", SL:DescribeItem(99001).bound, true)

bags[8846] = 30
states = SL:RowStates()
t("30 Gromsblood su 60: non e' pronta", states[2].ready, false)
t("ne mancano 30", states[2].missing[8846], 30)
t("perche' mancano", states[2].reason, "missing")
t("e non parte", #SL:ReadyOrderRows(), 0)
bags[8846] = 60

-- Una seconda riga per Tizio che usa il Dreamfoil che la mia gia' prende.
local second = SL:OrderFrom(13446, nil, "Tizio Rossi")
SL:SetCrafter(second, "Tizio Rossi")
RECIPES[13446].reagents = { { itemID = 13463, count = 3 } }
states = SL:RowStates()
t("la riga dopo la mia: il Dreamfoil e' gia' preso", states[3].reason, "missing")
t("ne mancano 3", states[3].missing[13463], 3)
RECIPES[13446].reagents = { { itemID = 13464, count = 2 }, { itemID = 13465, count = 1 }, { itemID = 8925, count = 1 } }
SL:Remove(second)

local nobody = SL:Add(13446, 1)
states = SL:RowStates()
t("senza artigiano: da scegliere", states[3].reason, "choose-crafter")
t("e non parte", #SL:ReadyOrderRows(), 1)
SL:Remove(nobody)

RECIPES[55556] = { label = "Strange", createdItemID = 55556, reagents = { { itemID = 99999, count = 1 } } }
SL:OrderFrom(55556, nil, "Tizio Rossi")
states = SL:RowStates()
t("un materiale che il client non conosce ancora: si aspetta", states[3].reason, "checking")
SL:Remove(states[3].entry)
RECIPES[55556] = nil

_G.RecipeRegistry.Data.GetRecipeRequestability = function(_, key)
  if key == 13510 then return false, "bind-on-pickup" end
  return true
end
states = SL:RowStates()
t("un risultato vincolato non si ordina", states[2].reason, "not-orderable")
_G.RecipeRegistry.Data.GetRecipeRequestability = nil

RECIPES[12345] = { label = "Enchant Boots", reagents = { { itemID = 13463, count = 1 } } }
local enchant = SL:OrderFrom(12345, nil, "Tizio Rossi")
SL:SetDelivery(enchant, "Tizia Verdi")
plan = SL:OrderPlan(enchant)
t("un incantamento si consegna di persona", plan.mode, "trade")
t("e allora a nessun altro", plan.recipient, nil)
SL:Remove(enchant)
RECIPES[12345] = nil

print("\n== diventano ordini, e un ordine annullato torna ==")
local before = #sent
t("le righe ordinate escono", SL:TakeRows({ open }), true)
t("resta la mia", #SL:GetEntries(), 1)
t("un avviso, che dice perche'", sent[#sent].reason, "ordered")
t("due volte la stessa: niente", SL:TakeRows({ open }), false)
SL:ReturnOrder({ crafter = "Tizio Rossi", recipient = "Tizia Verdi", mode = "mail",
  lines = { { recipeKey = 13510, qty = 2 } }, crafterSupplies = { [8925] = true, [99001] = true } })
local back = SL:GetEntries()[2]
t("torna la riga di Tizio", back and back.crafter, "Tizio Rossi")
t("con i suoi craft", back and back.qty, 2)
t("e la stessa consegna", back and back.recipient, "Tizia Verdi")
t("il vial lo mette ancora lui", back and back.supply and back.supply[8925], true)
t("i vincolati non si segnano: li mette comunque", back and back.supply and back.supply[99001], nil)
SL:ReturnOrder({ crafter = "Tizio Rossi", lines = { { recipeKey = 13510, qty = 1 } } })
t("un altro ordine uguale si somma alla riga", back and back.qty, 3)
t("ordine senza righe: niente", SL:ReturnOrder({ crafter = "Tizio Rossi" }), false)
SL:Clear()

-- ------------------------------------------------------------ nel gioco

print("\n== i materiali: vendor, vincolati, prezzi ==")
freshAddon()
installGame({ [13463] = 5 })
SL = loadModules()
SL:Add(13444, 2)
local mats, _, altSource = SL:GetMaterials()
local g = byId(mats)
t("nessuna fonte per gli alt", altSource, nil)
t("Dreamfoil: 6 meno i 5 in borsa", g[13463].missing, 1)
t("il prezzo arriva da Market", g[13463].unitCost, 5000)
t("Crystal Vial costa meno dal venditore", g[8925].vendor, true)
t("e quindi non si cerca all'asta", SL.IsSearchable(g[8925]), false)
t("il nome arriva dal client", g[13463].name, "Dreamfoil")
RECIPES[55555] = { label = "Bound", reagents = { { itemID = 99001, count = 1 } } }
SL:Add(55555, 1)
mats = SL:GetMaterials()
g = byId(mats)
t("un oggetto vincolato si segna", g[99001].bound, true)
t("e non si cerca", SL.IsSearchable(g[99001]), false)
RECIPES[55555] = nil

print("\n== su Forever il nome arriva da C_Item, non da un globale ==")
-- Il client non ha piu' GetItemInfo globale: chiamarlo come tale dava nil, e la
-- lista mostrava "item:3172" con il punto di domanda.
local globalInfo = _G.GetItemInfo
_G.GetItemInfo = nil
_G.C_Item.GetItemInfo = globalInfo
_G.C_Item.GetItemInfoInstant = function(id) return id, nil, nil, nil, "instant" .. id end
g = byId(SL:GetMaterials())
t("il nome c'e' anche senza il globale", g[13463].name, "Dreamfoil")
t("l'icona anche", g[13463].icon, "icon13463")
_G.C_Item.GetItemInfo = function() return nil end   -- il server non ha ancora risposto
g = byId(SL:GetMaterials())
t("senza nome, l'icona arriva subito", g[13463].icon, "instant13463")
_G.GetItemInfo, _G.C_Item.GetItemInfo, _G.C_Item.GetItemInfoInstant = globalInfo, nil, nil

print("\n== gli alt: Syndicator, poi TSM ==")
_G.Syndicator = { API = {
  IsReady = function() return true end,
  GetInventoryInfoByItemID = function(id, sameRealm, sameFaction)
    if not (sameRealm and sameFaction) then return { characters = {} } end
    return { characters = {
      { character = "Kaedros", realmNormalized = "CamWoWEU4", bags = 5, bank = 0, mail = 0 },
      { character = "Rhazelyn", realmNormalized = "CamWoWEU4", bags = 1, bank = 2, mail = 3, equipped = 9 },
    } }
  end,
} }
t("Syndicator e' la fonte", SL:GetAltSource(), "Syndicator")
t("borse + banca + posta degli altri, non le mie", SL:GetAltCount(13463), 6)
-- Forever: nomi unici nella regione, nome e cognome in due valori, il
-- regolamento al posto del reame (come li salva Syndicator).
local savedUnitName = _G.UnitName
_G.RegionalUniqueNamesEnabled = function() return true end
_G.UnitName = function() return "Kaedros", "Davian" end
_G.Syndicator.API.GetInventoryInfoByItemID = function()
  return { characters = {
    { character = "Kaedros Davian", realmNormalized = "PvE", bags = 0, bank = 6, mail = 0 },
    { character = "Rhazelyn Davian", realmNormalized = "PvE", bags = 0, bank = 0, mail = 0 },
  } }
end
t("con nome e cognome: la mia banca non conta fra gli alt", SL:GetAltCount(13463), 0)
_G.Syndicator.API.GetInventoryInfoByItemID = function()
  return { characters = {
    { character = "Kaedros Davian", realmNormalized = "PvE", bags = 0, bank = 6, mail = 0 },
    { character = "Rhazelyn Davian", realmNormalized = "PvE", bags = 1, bank = 0, mail = 2 },
  } }
end
t("quella dell'altro si'", SL:GetAltCount(13463), 3)
_G.RegionalUniqueNamesEnabled, _G.UnitName = nil, savedUnitName
_G.Syndicator.API.IsReady = function() return false end
_G.TSM_API = { GetPlayerTotals = function(itemString)
  if itemString == "i:13463" then return 5, 7, 0, 0 end
  return 0, 0, 0, 0
end }
t("Syndicator non pronto: TSM", SL:GetAltSource(), "TSM")
t("gli alt secondo TSM", SL:GetAltCount(13463), 7)
_G.TSM_API.GetPlayerTotals = function() error("TSM rotto") end
t("un errore di TSM non rompe la lista", SL:GetAltCount(13463), 0)
_G.Syndicator, _G.TSM_API = nil, nil

print("\n== il tooltip: quanto serve, quanto manca ==")
local need, missing = SL:GetItemNeed(13463)
t("serve", need, 6)
t("manca", missing, 1)
t("un oggetto che non serve: niente", SL:GetItemNeed(4306), nil)

print("\n== dalle ricette del client al registro ==")
t("lo spell diventa l'oggetto prodotto", SL:RecipeKeyFromSpell(17635), 13510)
t("senza oggetto, lo spell negativo", SL:RecipeKeyFromSpell(12345), -12345)
t("una ricetta sconosciuta: niente", SL:RecipeKeyFromSpell(99999), nil)

print("\n== import: tracciate e coda di TSM ==")
freshAddon()
installGame()
SL = loadModules()
SL:Add(13446, 3)
_G.C_TradeSkillUI = { GetRecipesTracked = function(isRecraft)
  if isRecraft then return {} end
  return { 17635, 17556, 99999 }
end }
local added, unknown = SL:ImportTracked()
t("tracciate: una nuova", added, 1)
t("la sconosciuta si conta", unknown, 1)
t("quella gia' in lista non cambia", SL:FindAny(13446).qty, 3)
SL:ImportTracked()
t("un secondo import non raddoppia", SL:FindAny(13510).qty, 1)

local queue = { "r:17580", "i:13444", 4, "r:17556", "i:13446", 2, "r:17635", "i:13510", 6, "r:99999", "i:1", 1 }
_G.TSM_API = { CraftingQueueIterator = function()
  return function(tbl, index)
    index = index + 1
    local base = (index - 1) * 3
    if tbl[base + 1] == nil then return nil end
    return index, tbl[base + 1], tbl[base + 2], tbl[base + 3]
  end, queue, 0
end }
added, unknown = SL:ImportTSMQueue()
t("dalla coda: tre ricette note", added, 3)
t("una sconosciuta", unknown, 1)
t("nuova con la quantita' della coda", SL:FindAny(13444).qty, 4)
t("gia' in lista con di piu': resta", SL:FindAny(13446).qty, 3)
t("gia' in lista con di meno: sale", SL:FindAny(13510).qty, 6)
SL:ImportTSMQueue()
t("una seconda volta non somma", SL:FindAny(13444).qty, 4)

print("\n== all'asta ==")
freshAddon()
installGame()
SL = loadModules()
SL:Add(13446, 5)
mats = SL:GetMaterials()
local ok, why = SL:SearchAtAuction(mats)
t("asta chiusa: non si cerca", why, "closed")
SL.auctionHouseOpen = true
_G.TSM_API = { IsUIVisible = function(ui) return ui == "AUCTION" end }
ok, why = SL:SearchAtAuction(mats)
t("con l'asta di TSM a schermo: la stringa per TSM", why, "tsm-ui")
-- Un oggetto solo lo cerca TSM, che si aggancia a HandleModifiedItemClick.
local linked = {}
_G.HandleModifiedItemClick = function(link) linked[#linked + 1] = link return true end
ok, why = SL:SearchAtAuction(mats)
t("piu' oggetti: a TSM non arriva niente", #linked, 0)
local one = { { itemID = 13463, missing = 1, vendor = false } }
ok, why = SL:SearchAtAuction(one)
t("un oggetto solo: lo cerca TSM", ok, true)
t("con il suo link", linked[1], "|Hitem:13463|h[Dreamfoil]|h")
_G.HandleModifiedItemClick = function() return false end
ok, why = SL:SearchAtAuction(one)
t("se TSM non la prende, la stringa", why, "tsm-ui")
_G.HandleModifiedItemClick = function() error("rotto") end
ok, why = SL:SearchAtAuction(one)
t("e anche se si rompe", why, "tsm-ui")
_G.HandleModifiedItemClick = nil
_G.TSM_API = nil
ok, why = SL:SearchAtAuction(mats)
t("senza Auctionator, piu' oggetti: uno alla volta", why, "no-auctionator")

local searched, saved, savedName
_G.Auctionator = { API = { v1 = {
  MultiSearchAdvanced = function(caller, terms) searched = { caller = caller, terms = terms } end,
  ConvertToSearchString = function(_, term) return '"' .. term.searchString .. '";;;;;;;;;;' .. term.quantity end,
  CreateShoppingList = function(_, name, strings) savedName, saved = name, strings end,
} } }
local doneOk
ok = SL:SearchAtAuction(mats, function(done) doneOk = done end)
t("con Auctionator parte", ok, true)
t("e lo dice", doneOk, true)
t("chi chiama si presenta", searched and searched.caller, "Recipe Registry")
-- Golden Sansam 10, Mountain Silversage 5; il Crystal Vial e' del venditore
t("due termini, senza il vial del venditore", searched and #searched.terms, 2)
t("con la quantita'", searched and searched.terms[1].quantity, 10)
_G.Auctionator.API.v1.MultiSearchAdvanced = function() error("Auction house is not open") end
SL:SearchAtAuction(mats, function(done, reason) doneOk = reason end)
t("se Auctionator rifiuta, si dice", doneOk, "failed")

SL.auctionHouseOpen = false
ok = SL:SaveAuctionatorList(mats, function(done) doneOk = done end)
t("la lista salvata si fa anche lontano dall'asta", ok, true)
t("con il nostro nome", savedName, "Recipe Registry")
t("una stringa per oggetto", saved and #saved, 2)

print("\n== i materiali che metto io negli ordini ricevuti ==")
freshAddon()
installGame({ [8925] = 1 })
SL = loadModules()
local received = {
  -- 3 Flask, 1 gia' fatta: per le 2 che mancano metto vial e Stonescale Oil
  { key = "in:A", status = "crafting", requester = "Caio Bianchi", crafterSupplies = { [8925] = true, [13423] = true },
    lines = { { recipeKey = 13510, qty = 3 } }, crafted = { [13510] = 1 } },
  { key = "in:B", status = "received", requester = "Tizio Rossi", crafterSupplies = { [8925] = true },
    lines = { { recipeKey = 13446, qty = 2 } } },
  -- tutto dal committente
  { key = "in:C", status = "materials", requester = "Sempronio", crafterSupplies = {},
    lines = { { recipeKey = 13444, qty = 4 } } },
  -- gia' consegnato
  { key = "in:D", status = "shipped", requester = "Altro", crafterSupplies = { [8925] = true },
    lines = { { recipeKey = 13444, qty = 9 } } },
  -- una ricetta che il registro non conosce
  { key = "in:E", status = "received", requester = "Altro", crafterSupplies = { [8925] = true },
    lines = { { recipeKey = 55555, qty = 1 } } },
}
_G.RecipeRegistry.OrderStore = {
  WORKING = { received = true, materials = true, crafting = true },
  List = function(_, side) return side == "in" and received or {} end,
  Remaining = function(_, order, recipeKey)
    local wanted = 0
    for _, line in ipairs(order.lines) do
      if line.recipeKey == recipeKey then wanted = wanted + line.qty end
    end
    return math.max(0, wanted - ((order.crafted or {})[recipeKey] or 0))
  end,
}
local crafterMats, crafterUnresolved = SL:GetCrafterMaterials()
local cm = byId(crafterMats)
t("due oggetti: vial e Stonescale Oil", #crafterMats, 2)
t("vial: 2 per le Flask che mancano, 2 per le pozioni", cm[8925] and cm[8925].need, 4)
t("in borsa ce n'e' uno", cm[8925] and cm[8925].have, 1)
t("ne mancano 3", cm[8925] and cm[8925].missing, 3)
t("e' del venditore", cm[8925] and cm[8925].vendor, true)
t("Stonescale Oil: 10 per craft, 2 craft", cm[13423] and cm[13423].need, 20)
t("niente Gromsblood: lo manda Caio", cm[8846], nil)
t("niente dall'ordine gia' consegnato ne' da quello del committente", cm[13463], nil)
t("il vial dice per quali ordini", cm[8925] and #cm[8925].uses, 2)
t("con l'ordine dentro", cm[8925] and cm[8925].uses[1].entry.order.requester, "Caio Bianchi")
t("la ricetta sconosciuta si conta a parte", #crafterUnresolved, 1)
-- La borsa meno quello che e' arrivato per gli altri ordini (Crafting:FreeCount):
-- la fiala mandata per un ordine non e' mia per un altro (27/12).
_G.RecipeRegistry.Crafting = {
  Reserved = function() return { ["in:C"] = { [8925] = 1 } } end,
  FreeCount = function(_, itemID, exceptKey, reserved)
    local taken = 0
    for key, items in pairs(reserved) do
      if key ~= exceptKey then taken = taken + (items[itemID] or 0) end
    end
    return math.max(0, (itemID == 8925 and 1 or 0) - taken)
  end,
}
cm = byId((SL:GetCrafterMaterials()))
t("la fiala in borsa e' di un altro ordine: per me zero", cm[8925] and cm[8925].have, 0)
t("e ne mancano 4", cm[8925] and cm[8925].missing, 4)
_G.RecipeRegistry.Crafting = nil
t("ci sono ordini da craftare", SL:HasWorkingOrders(), true)
local beforeInventory = #sent
SL:OnInventoryChanged()
t("lista vuota, ma le borse contano per gli ordini", #sent > beforeInventory and sent[#sent].reason, "inventory")
received = {}
t("senza ordini, niente", #SL:GetCrafterMaterials(), 0)
t("e niente da craftare", SL:HasWorkingOrders(), false)
beforeInventory = #sent
SL:OnInventoryChanged()
t("lista vuota e niente ordini: le borse non svegliano nessuno", #sent, beforeInventory)

print("\n== un reagente che l'artigiano fa: si mandano i suoi materiali ==")
freshAddon()
ITEMS[14047] = { "Runecloth", 1 }
ITEMS[14048] = { "Bolt of Runecloth", 1 }
ITEMS[8343] = { "Heavy Silken Thread", 1 }
installGame({ [14047] = 200, [8343] = 10 })
installCrafters()
RECIPES[14048] = { label = "Bolt of Runecloth", createdItemID = 14048, numCreated = 1,
  reagents = { { itemID = 14047, count = 4 } } }
RECIPES[13858] = { label = "Runecloth Robe", createdItemID = 13858, numCreated = 1,
  reagents = { { itemID = 14048, count = 8 }, { itemID = 8343, count = 2 } } }
CRAFTERS[13858] = { { memberKey = "Tizio Rossi" } }
CRAFTERS[14048] = { { memberKey = "Tizio Rossi" } }
SL, Planner = loadModules()
local convCrafts, convBase = Planner.ConvertReagent(24, RECIPES[14048])
t("24 bolt da 1 a craft: 24 craft", convCrafts, 24)
t("96 Runecloth", convBase[1] and convBase[1].amount, 96)
t("7 pezzi, 5 a craft: 2 craft, per eccesso",
  (Planner.ConvertReagent(7, { numCreated = 5, reagents = { { itemID = 1, count = 2 } } })), 2)
local robe = SL:OrderFrom(13858, "Tailoring", "Tizio Rossi", 3)
t("il sarto sa fare i bolt", SL:ReagentRecipe(robe, 14048) ~= nil, true)
t("la Runecloth no", SL:ReagentRecipe(robe, 14047), nil)
t("all'inizio i bolt li mando io", SL:ReagentSource(robe, 14048), "me")
local convPlan = SL:OrderPlan(robe)
t("prima: 24 bolt in busta", convPlan.send[14048], 24)
t("scelta: li fa lui", (SL:SetReagentSource(robe, 14048, "crafts")), true)
t("e la riga lo ricorda", SL:ReagentSource(robe, 14048), "crafts")
convPlan = SL:OrderPlan(robe)
t("i bolt spariscono dalla busta", convPlan.send[14048], nil)
t("al loro posto 96 Runecloth", convPlan.send[14047], 96)
t("il filo resta: 2 a veste", convPlan.send[8343], 6)
t("una riga del bolt", #convPlan.parts, 1)
t("con 24 craft", convPlan.parts[1] and convPlan.parts[1].qty, 24)
local convMats = byId((SL:GetMaterials()))
t("nei materiali: 96 Runecloth", convMats[14047] and convMats[14047].need, 96)
t("niente bolt", convMats[14048], nil)
t("la Runecloth dice per quale reagente", convMats[14047] and convMats[14047].uses[1].via, 14048)
local convGroups = SL:GetMaterialGroups()
t("il gruppo porta il bolt che fa lui", convGroups[1] and #convGroups[1].parts, 1)
local convGroupMats = byId(convGroups[1] and convGroups[1].materials or {})
t("e la Runecloth nel gruppo", convGroupMats[14047] and convGroupMats[14047].need, 96)
t("che le borse coprono", convGroups[1] and convGroups[1].covered, true)
local convRows = SL:ReadyOrderRows()
t("la riga e' pronta", #convRows, 1)
local convOrders = Planner.GroupOrders(convRows, 8)
t("un ordine", #convOrders, 1)
t("due righe", convOrders[1] and #convOrders[1].lines, 2)
t("prima il bolt", convOrders[1] and convOrders[1].lines[1].recipeKey, 14048)
t("segnato come reagente", convOrders[1] and convOrders[1].lines[1].part, true)
t("poi la veste", convOrders[1] and convOrders[1].lines[2].recipeKey, 13858)
t("in busta la Runecloth", convOrders[1] and convOrders[1].materials[14047], 96)
t("e non i bolt", convOrders[1] and convOrders[1].materials[14048], nil)
local mixed = Planner.GroupOrders({
  { crafter = "T", recipeKey = 14048, qty = 10, send = {} },
  { crafter = "T", recipeKey = 13858, qty = 3, send = {}, parts = { { recipeKey = 14048, qty = 24 } } },
}, 8)
t("i bolt per me e quelli per la veste: righe diverse", #mixed[1].lines, 3)
t("il reagente va prima", mixed[1].lines[1].part, true)
t("i bolt per me si consegnano", mixed[1].lines[2].part, nil)
t("e restano 10", mixed[1].lines[2].qty, 10)
local tooMany = Planner.GroupOrders({
  { crafter = "T", recipeKey = 1, qty = 1, send = {} },
  { crafter = "T", recipeKey = 13858, qty = 3, send = {}, parts = { { recipeKey = 14048, qty = 24 } } },
}, 2)
t("riga e reagente non stanno nelle righe rimaste: un ordine nuovo", #tooMany, 2)
SL:TakeRows({ robe })
SL:ReturnOrder({ crafter = "Tizio Rossi",
  lines = { { recipeKey = 14048, qty = 24, part = true }, { recipeKey = 13858, qty = 3 } } })
local robeBack = SL:GetEntries()[1]
t("un ordine annullato: torna la veste sola", #SL:GetEntries(), 1)
t("con 3 craft", robeBack and robeBack.qty, 3)
t("e la scelta dei bolt", robeBack and robeBack.convert and robeBack.convert[14048], true)
t("il bolt fatto da lui non e' un'altra cosa da chiedere", SL:ReagentSource(robeBack, 14048), "crafts")
t("lo mette lui: la scelta si sposta", (SL:SetReagentSource(robeBack, 14048, "crafter")), true)
t("niente piu' conversione", robeBack.convert, nil)
t("e ora lo mette lui", robeBack.supply and robeBack.supply[14048], true)
SL:SetReagentSource(robeBack, 14048, "crafts")
SL:SetCrafter(robeBack, "Sempronio")
t("un altro artigiano: la scelta si perde", robeBack.convert, nil)
t("che non sa fare i bolt", (SL:SetReagentSource(robeBack, 14048, "crafts")), false)
t("un vincolato non si sceglie", (SL:SetReagentSource(robeBack, 99001, "crafts")), false)

print("\n== una riga mia: i bolt che so fare, solo quelli che mancano (27/12) ==")
freshAddon()
installGame({ [14047] = 200, [8343] = 10, [14048] = 4 })
installCrafters()
CRAFTERS[13858] = { { memberKey = ME } }
CRAFTERS[14048] = { { memberKey = ME } }
SL, Planner = loadModules()
local myRobe = SL:Add(13858, 1)
t("la veste e' mia", SL:CrafterKind(myRobe), "me")
local selfParts = SL:SelfParts(myRobe)
t("8 bolt, 4 in borsa: se ne craftano 4", selfParts[1] and selfParts[1].qty, 4)
t("dalla Runecloth", selfParts[1] and selfParts[1].base[1].amount, 16)
local selfMats = byId((SL:GetMaterials()))
t("dei bolt resta quello in borsa", selfMats[14048] and selfMats[14048].need, 4)
t("al posto degli altri 4: 16 Runecloth", selfMats[14047] and selfMats[14047].need, 16)
t("che dice per quale reagente", selfMats[14047] and selfMats[14047].uses[1].via, 14048)
t("il filo non cambia", selfMats[8343] and selfMats[8343].need, 2)
local selfState = SL:RowStates()[1]
t("pronta: in borsa c'e' tutto per bolt e veste", selfState.ready, true)
t("e sa che prima vengono i bolt", selfState.parts and #selfState.parts, 1)
local selfGroup = SL:GetMaterialGroups()[1]
t("il gruppo porta il bolt da craftare", selfGroup and #selfGroup.parts, 1)
t("un clic lo spegne", select(2, SL:ToggleSelfCraft(myRobe, 14048)), "buy")
t("niente piu' scomposizione", #SL:SelfParts(myRobe), 0)
selfMats = byId((SL:GetMaterials()))
t("i bolt tornano 8", selfMats[14048] and selfMats[14048].need, 8)
t("e mancano", SL:RowStates()[1].missing[14048], 4)
t("un altro clic la riaccende", select(2, SL:ToggleSelfCraft(myRobe, 14048)), "craft")
t("la Runecloth non si sa fare", select(2, SL:ToggleSelfCraft(myRobe, 14047)), "unknown")
local secondRobe = SL:Add(13858, 1, "Tailoring", ME)
if secondRobe == myRobe then secondRobe = nil end
if secondRobe then
  t("la seconda veste: i 4 bolt li ha presi la prima, se ne craftano 8", SL:SelfParts(secondRobe)[1].qty, 8)
  SL:Remove(secondRobe)
else
  t("la stessa ricetta si somma alla riga: 2 vesti, 12 bolt da craftare", SL:SelfParts(myRobe)[1].qty, 12)
end
installGame({ [14047] = 200, [8343] = 10, [14048] = 30 })
t("con i bolt in borsa non si crafta niente", #SL:SelfParts(myRobe), 0)
installGame({ [14047] = 200, [8343] = 10 })
CRAFTERS[14048] = { { memberKey = "Tizio Rossi" } }
t("se i bolt li sa fare solo un altro, niente", #SL:SelfParts(myRobe), 0)
CRAFTERS[14048] = { { memberKey = ME } }

print("\n== i materiali di una riga si chiudono sotto la sua intestazione ==")
t("un clic la chiude", SL:ToggleCollapsed(myRobe), true)
SL:LoadStore()
local reloaded = SL:Find(myRobe.recipeKey, myRobe.profession)
t("e resta chiusa dopo un reload", reloaded and reloaded.collapsed, true)
t("un altro clic la riapre", SL:ToggleCollapsed(reloaded), false)
t("aperta non porta il campo", reloaded.collapsed, nil)
t("senza riga niente", SL:ToggleCollapsed(nil), nil)

-- Le liste che si rifanno spesso: si salvano con un nome e si rimettono in
-- lista con un clic (l'utente, 27/12).
print("\n== le liste salvate ==")
freshAddon()
installGame()
installCrafters()
SL = loadModules()
local potions = SL:Add(13444, 20)
local flask = SL:OrderFrom(13510, nil, "Tizio Rossi", 2)
SL:SetDelivery(flask, nil, true)
SL:ToggleCollapsed(potions)
t("una lista vuota non si salva", select(2, (function() local s = SL:GetEntries(); local keep = {}
  for i, e in ipairs(s) do keep[i] = e; s[i] = nil end
  local a, b = SL:SaveList("Raid")
  for i, e in ipairs(keep) do s[i] = e end
  return a, b end)()), "empty")
t("senza nome no", select(2, SL:SaveList("   ")), "name")
local saved, how = SL:SaveList("  Raid  ")
t("salvata", how, "new")
t("il nome senza spazi", saved.name, "Raid")
t("con le due righe", #saved.entries, 2)
t("l'artigiano resta", saved.entries[2].crafter, "Tizio Rossi")
t("e la consegna di persona", saved.entries[2].trade, true)
t("chiusa o no non si salva", saved.entries[1].collapsed, nil)
t("lo stesso nome, in maiuscolo, aggiorna", select(2, SL:SaveList("RAID")), "updated")
t("e resta una", #SL:GetSavedLists(), 1)
t("col nome nuovo", SL:GetSavedLists()[1].name, "RAID")
t("una barra nel nome sparisce", SL.CleanListName("a|cffb"), "acffb")
t("un nome lungo si taglia", #SL.CleanListName(string.rep("x", 50)), SL.SAVED_NAME_MAX)
t("mai a meta' di una lettera", SL.CleanListName(string.rep("x", 31) .. "\195\168\195\168"),
  string.rep("x", 31))

SL:Clear()
local result = SL:AddSavedList("raid")
t("rimessa in lista: due righe", result and result.added, 2)
t("le pozioni, venti", SL:GetEntries()[1].qty, 20)
t("la fiasca da Tizio, di persona", SL:GetEntries()[2].crafter == "Tizio Rossi" and SL:GetEntries()[2].trade, true)
t("una riga in lista non e' quella salvata", SL:GetEntries()[1] ~= SL:GetSavedLists()[1].entries[1], true)
result = SL:AddSavedList("Raid")
t("di nuovo: niente righe nuove", result.added, 0)
t("salgono le quantita'", SL:GetEntries()[1].qty, 40)
t("tutte e due", result.merged, 2)

SL:Clear()
CRAFTERS[13510] = { { memberKey = "Caio Bianchi" } }
result = SL:AddSavedList("Raid")
t("Tizio non la sa piu' fare: la riga torna senza artigiano", SL:GetEntries()[2].crafter, nil)
t("e senza la consegna concordata con lui", SL:GetEntries()[2].trade, nil)
t("lo dice", result.unassigned, 1)
CRAFTERS[13510] = { { memberKey = "Tizio Rossi" } }
t("una lista che non c'e'", SL:AddSavedList("Nope"), nil)

SL:LoadStore()
t("dopo un reload c'e' ancora", SL:FindSavedList("raid") ~= nil, true)
_G.RecipeRegistryOrdersDB.saved[#_G.RecipeRegistryOrdersDB.saved + 1] = { name = "raid", entries = { { recipeKey = 1, qty = 1 } } }
_G.RecipeRegistryOrdersDB.saved[#_G.RecipeRegistryOrdersDB.saved + 1] = { name = "Rotta", entries = { { qty = 1 } } }
SL:LoadStore()
t("due con lo stesso nome: ne resta una", #SL:GetSavedLists(), 1)
for i = 2, SL.MAX_SAVED do SL:SaveList("List " .. i) end
t("fino al massimo", #SL:GetSavedLists(), SL.MAX_SAVED)
t("oltre no", select(2, SL:SaveList("One more")), "full")
t("ma aggiornare si'", select(2, SL:SaveList("List 2")), "updated")
t("si elimina", SL:DeleteSavedList("list 2"), true)
t("e non c'e' piu'", SL:FindSavedList("List 2"), nil)
t("eliminare una che non c'e'", SL:DeleteSavedList("List 2"), false)

print(fails == 0 and "\nTUTTO OK" or ("\n" .. fails .. " FALLITI"))
os.exit(fails == 0 and 0 or 1)
