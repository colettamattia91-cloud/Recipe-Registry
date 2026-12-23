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
  _G.C_Item = { GetItemCount = function(id, includeBank) return includeBank and (own[id] or 0) or 0 end }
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

print("\n== l'inventario: tuo, degli alt, e quanto manca ==")
Planner.ApplyInventory(materials, {
  own = function(id) return ({ [13463] = 12, [8925] = 40 })[id] or 0 end,
  alts = function(id) return ({ [13463] = 10 })[id] or 0 end,
})
t("Dreamfoil: 30 - 12 - 10", m[13463].missing, 8)
t("Crystal Vial: ne hai piu' del necessario", m[8925].missing, 0)
Planner.ApplyInventory(materials, { own = function() return 0 end })
t("senza fonte per gli alt: alts e' nil, non zero", m[13463].alts, nil)
t("e manca tutto", m[13463].missing, 30)

print("\n== la stringa per TSM ==")
Planner.ApplyInventory(materials, {
  own = function(id) return ({ [13463] = 2, [8925] = 15 })[id] or 0 end,
})
local tsm = Planner.TSMString(materials, function(x) return x.itemID ~= 13467 end)
t("solo quello che manca e si cerca", tsm, "i:13463/x28;i:13464/x10;i:13465/x5")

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

print("\n== un ordine partito scala la lista ==")
SL:Add(13444, 3)
SL:Add(13510, 2)
local before = #sent
t("parte un ordine di 2: la voce scende", SL:TakeOrdered({ { recipeKey = 13444, qty = 2 } }), true)
t("da 3 a 1", SL:CountCrafts(13444), 1)
t("un avviso solo", #sent - before, 1)
t("che dice perche'", sent[#sent].reason, "ordered")
SL:TakeOrdered({ { recipeKey = 13444, qty = 5 }, { recipeKey = 13510, qty = 1 } })
t("un ordine piu' grande della voce la toglie", SL:CountCrafts(13444), 0)
t("l'altra riga dello stesso ordine scende", SL:CountCrafts(13510), 1)
before = #sent
t("una ricetta che non e' in lista: niente", SL:TakeOrdered({ { recipeKey = 13446, qty = 1 } }), false)
t("e nessun avviso", #sent - before, 0)
SL:Clear()
SL:Add(13444, 2, "Alchemy")
SL:Add(13444, 3, "Mining")
SL:TakeOrdered({ { recipeKey = "13444", qty = 4 } })
t("due mestieri: si scala dalla prima e poi dalla seconda", SL:CountCrafts(13444), 1)
t("la prima e' uscita", #SL:GetEntries(), 1)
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

print(fails == 0 and "\nTUTTO OK" or ("\n" .. fails .. " FALLITI"))
os.exit(fails == 0 and 0 or 1)
