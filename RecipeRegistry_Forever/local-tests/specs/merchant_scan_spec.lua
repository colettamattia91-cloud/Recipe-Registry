-- La lettura dei prezzi dei mercanti (Market:ScanMerchantPrices).
--
-- Su Forever GetMerchantItemInfo non c'e': la finestra del mercante legge
-- C_MerchantFrame.GetItemInfo, che torna una tabella. La lettura cercava il
-- globale, non lo trovava e usciva prima del primo oggetto: nessun prezzo di
-- mercante salvato, e la lista della spesa cercava all'asta anche il Crystal
-- Vial. Qui il mercante e' finto con la forma letta dal codice Blizzard di
-- Forever (build 71542, Blizzard_UIPanels_Game/Mainline/MerchantFrame.lua).

local fails = 0
local function t(label, got, want)
  local ok = (got == want)
  if not ok then fails = fails + 1 end
  print(string.format("%-4s %-60s %s", ok and "ok" or "FAIL", label, tostring(got)))
end

-- Reagenti noti ai metadati: solo questi si ricordano.
local REAGENTS = { [8925] = true, [14341] = true, [2324] = true, [12360] = true }

-- Quello che il mercante ha sul banco.
local STOCK = {
  { id = 8925,  name = "Crystal Vial", price = 400, stackCount = 1, numAvailable = -1 },
  { id = 14341, name = "Rune Thread",  price = 25000, stackCount = 5, numAvailable = -1 },
  { id = 12360, name = "Arcanite Bar", price = 600, stackCount = 1, numAvailable = 2 },  -- scorta limitata
  { id = 2324,  name = "Bleach",       price = 0, stackCount = 1, numAvailable = -1, hasExtendedCost = true },
  { id = 4306,  name = "Silk Cloth",   price = 100, stackCount = 1, numAvailable = -1 },  -- non e' un reagente qui
}

local refreshed
local function freshAddon()
  refreshed = 0
  _G.RecipeRegistry = {
    NewModule = function(_, name)
      return {
        RegisterEvent = function() end,
        ScheduleTimer = function() return {} end,
        CancelTimer = function() end,
      }
    end,
    db = { global = {} },
    RecipeMetadata = { GetReagentItemIds = function() return REAGENTS end },
    RequestRefresh = function() refreshed = refreshed + 1 end,
    Trace = function() end,
  }
  _G.C_Item, _G.C_Spell, _G.C_MerchantFrame = nil, nil, nil
  _G.GetMerchantItemInfo, _G.GetMerchantItemID, _G.GetMerchantItemLink = nil, nil, nil
  _G.TSM_API, _G.TSM_API_FOUR, _G.Auctionator = nil, nil, nil
  _G.GetMerchantNumItems = function() return #STOCK end
  dofile("Core/Compat.lua")
  dofile("Integrations/Market.lua")
  local Market = _G.RecipeRegistry.Market
  Market:OnInitialize()
  return Market
end

local function link(row)
  return "|cffffffff|Hitem:" .. row.id .. "::::::::60:::::|h[" .. row.name .. "]|h|r"
end

print("== Forever: C_MerchantFrame.GetItemInfo, nessun globale ==")
local Market = freshAddon()
_G.C_MerchantFrame = {
  GetItemInfo = function(index)
    local row = STOCK[index]
    if not row then return nil end
    return {
      name = row.name, texture = 1, price = row.price, stackCount = row.stackCount,
      numAvailable = row.numAvailable, isPurchasable = true, isUsable = true,
      hasExtendedCost = row.hasExtendedCost or false,
    }
  end,
}
_G.GetMerchantItemID = function(index) return STOCK[index] and STOCK[index].id end
t("impara il vial e il filo", Market:ScanMerchantPrices(), 2)
local store = _G.RecipeRegistry.db.global.vendorPrices
t("Crystal Vial a 4s", store and store[8925], 400)
t("Rune Thread, prezzo per unita' (stack da 5)", store and store[14341], 5000)
t("scorta limitata: non e' un prezzo", store and store[12360], nil)
t("pagato in valuta: saltato", store and store[2324], nil)
t("non reagente: non si ricorda", store and store[4306], nil)
t("chiede un aggiornamento", refreshed, 1)
local price, source = Market:GetMaterialCost(8925)
t("il costo del vial viene dal mercante", source, "Vendor")
t("e vale 4s", price, 400)
t("di nuovo, niente di nuovo", Market:ScanMerchantPrices(), 0)

print("\n== senza GetMerchantItemID: l'oggetto dal link ==")
Market = freshAddon()
_G.C_MerchantFrame = {
  GetItemInfo = function(index)
    local row = STOCK[index]
    return row and { name = row.name, price = row.price, stackCount = row.stackCount,
      numAvailable = row.numAvailable, hasExtendedCost = row.hasExtendedCost or false }
  end,
}
_G.GetMerchantItemLink = function(index) return STOCK[index] and link(STOCK[index]) end
t("impara lo stesso", Market:ScanMerchantPrices(), 2)

print("\n== il client classico: il globale come prima ==")
Market = freshAddon()
_G.GetMerchantItemInfo = function(index)
  local row = STOCK[index]
  if not row then return nil end
  return row.name, 1, row.price, row.stackCount, row.numAvailable, true, true, row.hasExtendedCost or false
end
_G.GetMerchantItemLink = function(index) return STOCK[index] and link(STOCK[index]) end
t("impara il vial e il filo", Market:ScanMerchantPrices(), 2)
t("filo per unita'", _G.RecipeRegistry.db.global.vendorPrices[14341], 5000)

print("\n== nessuna delle due: niente, senza errori ==")
Market = freshAddon()
t("zero", Market:ScanMerchantPrices(), 0)
t("nessun prezzo", next(_G.RecipeRegistry.db.global.vendorPrices or {}), nil)

print(fails == 0 and "\nTUTTO OK" or ("\nFALLITI: " .. fails))
os.exit(fails == 0 and 0 or 1)
