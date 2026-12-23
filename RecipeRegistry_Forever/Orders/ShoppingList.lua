local Addon = _G.RecipeRegistry

-- La lista della spesa: le ricette che vuoi fare, quante volte, e cosa ti manca
-- per farle.
--
-- E' la fase 1 degli ordini di craft (docs/forever/craft-orders-design.md):
-- tutta locale, niente posta e niente sync. Il conto sta in ShoppingPlanner;
-- qui ci sono la memoria della lista e le domande al gioco e agli altri addon
-- -- quanti ne hai, quanti ne hanno gli alt, come si cerca all'asta.
--
-- Ogni domanda a un altro addon passa da un pcall: Syndicator, TSM e
-- Auctionator sono facoltativi, cambiano per conto loro, e un errore loro non
-- deve diventare una lista che non si apre.
local ShoppingList = Addon:NewModule("ShoppingList", "AceEvent-3.0", "AceTimer-3.0")
Addon.ShoppingList = ShoppingList

local Planner = Addon.ShoppingPlanner

local SCHEMA_VERSION = 1
local CALLER_ID = "Recipe Registry"
local AUCTIONATOR_LIST_NAME = "Recipe Registry"
local MAX_CRAFTS = 9999
-- Il segnale per chi mostra la lista: cambia la lista, l'inventario o i nomi.
local CHANGED_MESSAGE = "RR_SHOPPING_LIST_CHANGED"
ShoppingList.CHANGED_MESSAGE = CHANGED_MESSAGE

local floor, max, min = math.floor, math.max, math.min

-- ---------------------------------------------------------------- memoria

-- Una SavedVariables tutta sua, RecipeRegistryOrdersDB, e non un ramo di
-- RecipeRegistryDB: una lista rotta non deve poter toccare i dati delle
-- ricette, e si deve poter azzerare da sola. E' per account, perche' all'asta
-- si compra con chi c'e', non con chi ha messo la ricetta in lista.
local function sanitizeEntry(entry)
    if type(entry) ~= "table" then return nil end
    local key = tonumber(entry.recipeKey)
    if not key or key == 0 or key ~= floor(key) then return nil end
    local qty = Planner.PositiveInteger(entry.qty)
    if qty <= 0 then return nil end
    return {
        recipeKey = key,
        profession = type(entry.profession) == "string" and entry.profession ~= "" and entry.profession or nil,
        qty = min(qty, MAX_CRAFTS),
        addedAt = tonumber(entry.addedAt) or 0,
    }
end

function ShoppingList:LoadStore()
    local db = _G.RecipeRegistryOrdersDB
    if type(db) ~= "table" then
        db = {}
        _G.RecipeRegistryOrdersDB = db
    end
    db.schemaVersion = tonumber(db.schemaVersion) or SCHEMA_VERSION
    local clean = {}
    for _, entry in ipairs(type(db.list) == "table" and db.list or {}) do
        local sane = sanitizeEntry(entry)
        if sane then clean[#clean + 1] = sane end
    end
    db.list = clean
    self.store = db
    return db
end

function ShoppingList:OnInitialize()
    self:LoadStore()
end

function ShoppingList:GetEntries()
    return (self.store or self:LoadStore()).list
end

local function sameEntry(entry, recipeKey, profession)
    return entry.recipeKey == recipeKey and (entry.profession or nil) == (profession or nil)
end

function ShoppingList:Find(recipeKey, profession)
    recipeKey = tonumber(recipeKey)
    for index, entry in ipairs(self:GetEntries()) do
        if sameEntry(entry, recipeKey, profession) then
            return entry, index
        end
    end
    return nil
end

-- La voce di una ricetta in qualunque mestiere. Il mestiere distingue solo le
-- poche chiavi che due mestieri condividono (Gold Bar), e chi arriva senza
-- saperlo -- un import -- deve ritrovare la voce messa dal registro, non
-- aprirne una seconda.
function ShoppingList:FindAny(recipeKey)
    recipeKey = tonumber(recipeKey)
    for index, entry in ipairs(self:GetEntries()) do
        if entry.recipeKey == recipeKey then
            return entry, index
        end
    end
    return nil
end

-- Quante volte una ricetta e' in lista, comunque sia stata aggiunta.
function ShoppingList:CountCrafts(recipeKey)
    recipeKey = tonumber(recipeKey)
    local total = 0
    for _, entry in ipairs(self:GetEntries()) do
        if entry.recipeKey == recipeKey then total = total + entry.qty end
    end
    return total
end

function ShoppingList:Changed(reason)
    self._needByItem = nil
    self:SendMessage(CHANGED_MESSAGE, reason)
end

-- Aggiunge crafts craft (1 se non detto) a una ricetta, o la mette in lista.
function ShoppingList:Add(recipeKey, crafts, profession)
    recipeKey = tonumber(recipeKey)
    if not recipeKey or recipeKey == 0 then return nil end
    crafts = Planner.PositiveInteger(crafts == nil and 1 or crafts)
    if crafts <= 0 then return nil end
    local entry = self:Find(recipeKey, profession)
    if not entry then
        -- La stessa ricetta con e senza mestiere e' una voce sola; due mestieri
        -- diversi restano due.
        local any = self:FindAny(recipeKey)
        if any and (profession == nil or any.profession == nil) then
            entry = any
            entry.profession = entry.profession or profession
        end
    end
    if entry then
        entry.qty = min(MAX_CRAFTS, entry.qty + crafts)
    else
        entry = sanitizeEntry({ recipeKey = recipeKey, profession = profession, qty = crafts,
            addedAt = time and time() or 0 })
        local list = self:GetEntries()
        list[#list + 1] = entry
    end
    self:Changed("add")
    return entry
end

-- Zero toglie la voce: una ricetta da fare zero volte non e' in lista.
function ShoppingList:SetQuantity(entry, qty)
    if not entry then return false end
    qty = Planner.PositiveInteger(qty)
    if qty <= 0 then return self:Remove(entry) end
    entry.qty = min(MAX_CRAFTS, qty)
    self:Changed("quantity")
    return true
end

function ShoppingList:Remove(entry)
    local list = self:GetEntries()
    for index = #list, 1, -1 do
        if list[index] == entry then
            table.remove(list, index)
            self:Changed("remove")
            return true
        end
    end
    return false
end

-- I craft di un ordine partito escono dalla lista: li fa un altro. Scende la
-- voce della ricetta, in qualunque mestiere, e a zero esce; un ordine piu'
-- grande della voce la toglie e basta. Una ricetta che non e' in lista non
-- cambia niente.
function ShoppingList:TakeOrdered(lines)
    local changed = false
    for _, line in ipairs(lines or {}) do
        local recipeKey = tonumber(line.recipeKey)
        local left = Planner.PositiveInteger(line.qty)
        while recipeKey and left > 0 do
            local entry, index = self:FindAny(recipeKey)
            if not entry then break end
            local take = min(left, entry.qty)
            left = left - take
            if take >= entry.qty then
                table.remove(self:GetEntries(), index)
            else
                entry.qty = entry.qty - take
            end
            changed = true
        end
    end
    if changed then self:Changed("ordered") end
    return changed
end

function ShoppingList:Clear()
    local list = self:GetEntries()
    if #list == 0 then return false end
    for index = #list, 1, -1 do list[index] = nil end
    self:Changed("clear")
    return true
end

-- ---------------------------------------------------------------- ricette

-- Dal registro, non dal client: e' il punto di tutta la lista. La finestra
-- professioni di Blizzard conosce solo le ricette del personaggio; qui c'e'
-- qualunque ricetta di cui il registro sappia i reagenti, anche quelle che fa
-- un compagno.
function ShoppingList:ResolveRecipe(entry)
    local Data = Addon.Data
    if not (Data and Data.GetRecipeDisplayInfo) then return nil end
    local ok, info = pcall(Data.GetRecipeDisplayInfo, Data, entry.recipeKey, entry.profession)
    if not ok or type(info) ~= "table" then return nil end
    if Data.EnsureRecipeReagents then pcall(Data.EnsureRecipeReagents, Data, info) end
    if type(info.reagents) ~= "table" or #info.reagents == 0 then return nil end
    return info
end

-- Lo spell di una ricetta (il recipeID del client, o "r:<id>" di TSM) nella
-- chiave del registro: l'oggetto prodotto, o lo spell negativo se non ne
-- produce. E' la stessa regola di Data:LearnRecipeFromSignal quando il client
-- non da' i link della ricetta.
function ShoppingList:RecipeKeyFromSpell(spellID)
    spellID = tonumber(spellID)
    if not spellID or spellID <= 0 then return nil end
    local metadata = Addon.RecipeMetadata
    if not (metadata and metadata.GetRecipeInfo) then return nil end
    local ok, record = pcall(metadata.GetRecipeInfo, metadata, -spellID)
    if not ok or type(record) ~= "table" then return nil end
    return record.createdItemId or -spellID
end

-- ---------------------------------------------------------------- inventario

local function ownCount(itemID)
    local api = _G.C_Item
    if api and type(api.GetItemCount) == "function" then
        local ok, count = pcall(api.GetItemCount, itemID, true)
        if ok then return tonumber(count) or 0 end
    end
    if type(_G.GetItemCount) == "function" then
        local ok, count = pcall(_G.GetItemCount, itemID, true)
        if ok then return tonumber(count) or 0 end
    end
    return 0
end
ShoppingList.OwnCount = ownCount

local function syndicatorApi()
    local api = _G.Syndicator and _G.Syndicator.API
    if type(api) ~= "table" or type(api.GetInventoryInfoByItemID) ~= "function" then return nil end
    if type(api.IsReady) == "function" then
        local ok, ready = pcall(api.IsReady)
        if not ok or not ready then return nil end
    end
    return api
end

local function tsmTotals()
    local api = _G.TSM_API
    if type(api) == "table" and type(api.GetPlayerTotals) == "function" then return api end
    return nil
end

-- Chi conta gli alt: Syndicator se c'e', perche' conta anche equipaggiamento e
-- gilde e lo fa anche chi non usa TSM; altrimenti TSM; altrimenti nessuno, e
-- la colonna non c'e'.
function ShoppingList:GetAltSource()
    if syndicatorApi() then return "Syndicator" end
    if tsmTotals() then return "TSM" end
    return nil
end

local function playerIdentity()
    local name = _G.UnitName and _G.UnitName("player") or nil
    local realm = _G.GetNormalizedRealmName and _G.GetNormalizedRealmName() or nil
    return name, realm
end

-- Borse, banca e posta degli ALTRI personaggi, dello stesso reame e della
-- stessa fazione: quelli a cui si puo' chiedere di spedire.
function ShoppingList:GetAltCount(itemID)
    local api = syndicatorApi()
    if api then
        local ok, info = pcall(api.GetInventoryInfoByItemID, itemID, true, true)
        if not ok or type(info) ~= "table" then return 0 end
        local myName, myRealm = playerIdentity()
        local total = 0
        for _, row in ipairs(info.characters or {}) do
            local isMe = row.character == myName and (myRealm == nil or row.realmNormalized == myRealm)
            if not isMe then
                total = total + (tonumber(row.bags) or 0) + (tonumber(row.bank) or 0) + (tonumber(row.mail) or 0)
            end
        end
        return total
    end
    local tsm = tsmTotals()
    if tsm then
        local ok, _, alts = pcall(tsm.GetPlayerTotals, "i:" .. tostring(itemID))
        return ok and (tonumber(alts) or 0) or 0
    end
    return nil
end

-- ---------------------------------------------------------------- oggetti

-- Sempre da Compat: su Forever GetItemInfo non e' piu' un globale, c'e' solo
-- C_Item.GetItemInfo. Chiamato come globale tornava nil, e la lista mostrava
-- "item:3172" con il punto di domanda al posto di nome e icona.
local Compat = Addon.Compat

local function itemInfo(itemID)
    if not (Compat and Compat.GetItemInfo) then return nil end
    return Compat.GetItemInfo(itemID)
end

local function itemName(itemID)
    local name = itemInfo(itemID)
    return name
end

-- L'icona non aspetta il server: GetItemInfoInstant la sa subito, anche per un
-- oggetto di cui il client non ha ancora il nome.
local function itemIcon(itemID)
    if not (Compat and Compat.GetItemInfoInstant) then return nil end
    local _, _, _, _, icon = Compat.GetItemInfoInstant(itemID)
    return icon
end

-- Vincolato quando lo raccogli (1) o di missione (4): non si compra e non si
-- spedisce. Senza informazioni si presume di no: meglio cercare un oggetto in
-- piu' che tacere su uno che si poteva comprare. Il secondo valore dice se lo
-- si sa davvero: un ordine non parte su un "presumo".
local function isBound(itemID)
    local bindType = select(14, itemInfo(itemID))
    return bindType == 1 or bindType == 4, bindType ~= nil
end

-- Anche gli ordini ne hanno bisogno: un oggetto vincolato non si spedisce, lo
-- mette l'artigiano.
ShoppingList.ItemName = itemName
ShoppingList.ItemIcon = itemIcon
ShoppingList.IsBoundItem = isBound

local function isVendorSource(source)
    return type(source) == "string" and (source == "Vendor" or source:find("^TSM:vendor") ~= nil)
end

-- Una ricerca all'asta per oggetti che non ci sono, o che il venditore vende a
-- meno, e' tempo perso: restano in lista, ma non nelle ricerche.
local function searchable(material)
    return not material.bound and not material.vendor
end
ShoppingList.IsSearchable = searchable

-- ---------------------------------------------------------------- il conto

function ShoppingList:GetMaterials()
    local materials, unresolved = Planner.Aggregate(self:GetEntries(), function(entry)
        return self:ResolveRecipe(entry)
    end)
    local altSource = self:GetAltSource()
    Planner.ApplyInventory(materials, {
        own = ownCount,
        alts = altSource and function(itemID) return self:GetAltCount(itemID) end or nil,
    })
    local Market = Addon.Market
    for _, material in ipairs(materials) do
        local id = material.itemID
        local name, link, quality, _, _, _, _, _, _, icon = itemInfo(id)
        material.name, material.link, material.quality = name, link, quality
        material.icon = icon or itemIcon(id)
        material.bound = isBound(id)
        if Market and Market.GetMaterialCost then
            local ok, price, source = pcall(Market.GetMaterialCost, Market, id)
            if ok then
                material.unitCost, material.costSource = price, source
                material.vendor = isVendorSource(source)
            end
        end
    end
    self._needByItem = Planner.NeedByItem(materials)
    return materials, unresolved, altSource
end

function ShoppingList:GetMissingCost(materials)
    return Planner.MissingCost(materials, function(material) return material.unitCost end)
end

-- Per il tooltip: quanto serve di un oggetto e quanto ne manca, o nil se non
-- serve a niente in lista. Il fabbisogno si ricorda fino al prossimo cambio
-- della lista; l'inventario si legge ogni volta, perche' cambia di continuo.
function ShoppingList:GetItemNeed(itemID)
    itemID = tonumber(itemID)
    if not itemID or #self:GetEntries() == 0 then return nil end
    if not self._needByItem then
        local materials = Planner.Aggregate(self:GetEntries(), function(entry)
            return self:ResolveRecipe(entry)
        end)
        self._needByItem = Planner.NeedByItem(materials)
    end
    local need = self._needByItem[itemID]
    if not need then return nil end
    local have = ownCount(itemID) + (self:GetAltSource() and (self:GetAltCount(itemID) or 0) or 0)
    return need, max(0, need - have)
end

-- ---------------------------------------------------------------- l'asta

function ShoppingList:IsAuctionHouseOpen()
    return self.auctionHouseOpen == true
end

-- TSM sposta fuori dallo schermo la finestra d'asta di Blizzard e mostra la sua.
-- La finestra di Blizzard resta "aperta", quindi Auctionator accetta la ricerca,
-- ma i risultati finiscono dove nessuno li vede: con l'asta di TSM a schermo si
-- usa la stringa per TSM.
function ShoppingList:IsTSMAuctionShown()
    local api = _G.TSM_API
    if type(api) ~= "table" or type(api.IsUIVisible) ~= "function" then return false end
    local ok, shown = pcall(api.IsUIVisible, "AUCTION")
    return ok and shown == true
end

function ShoppingList:HasTSM()
    return type(_G.TSM_API) == "table"
end

local function auctionatorApi()
    local api = _G.Auctionator and _G.Auctionator.API and _G.Auctionator.API.v1
    if type(api) ~= "table" or type(api.MultiSearchAdvanced) ~= "function" then return nil end
    return api
end

function ShoppingList:HasAuctionator()
    return auctionatorApi() ~= nil
end

-- I nomi servono ad Auctionator, e il client li da' quando li ha. Chiede quelli
-- che mancano e richiama quando sono arrivati; senza gli strumenti del client
-- per aspettarli, richiama subito con quelli che ci sono.
local function withItemNames(materials, callback)
    local container = _G.ContinuableContainer
    local Item = _G.Item
    local pending = {}
    for _, material in ipairs(materials) do
        if not itemName(material.itemID) then pending[#pending + 1] = material.itemID end
    end
    if #pending == 0 or type(container) ~= "table" or type(Item) ~= "table" then
        callback()
        return
    end
    local ok = pcall(function()
        local waiting = container:Create()
        for _, itemID in ipairs(pending) do
            waiting:AddContinuable(Item:CreateFromItemID(itemID))
        end
        waiting:ContinueOnLoad(callback)
    end)
    if not ok then callback() end
end

local function blizzardSearch(name)
    local frame = _G.AuctionHouseFrame
    if type(frame) ~= "table" or not (frame.IsShown and frame:IsShown()) then return false end
    if type(frame.SetSearchText) ~= "function" then return false end
    local ok, accepted = pcall(frame.SetSearchText, frame, name)
    if not ok or accepted == false then return false end
    local bar = frame.SearchBar
    if type(bar) == "table" and type(bar.StartSearch) == "function" then
        return (pcall(bar.StartSearch, bar))
    end
    return false
end

-- Cerca all'asta gli oggetti dati, con le quantita' che mancano.
-- Restituisce true, o false e il motivo: "closed" (asta chiusa), "tsm-ui"
-- (a schermo c'e' l'asta di TSM), "nothing" (niente da cercare),
-- "no-auctionator" (senza Auctionator si cerca un oggetto alla volta),
-- "failed" (Auctionator ha rifiutato).
function ShoppingList:SearchAtAuction(materials, onDone)
    onDone = onDone or function() end
    if not self:IsAuctionHouseOpen() then return false, "closed" end
    if self:IsTSMAuctionShown() then return false, "tsm-ui" end
    local wanted = Planner.SearchableMissing(materials, searchable)
    if #wanted == 0 then return false, "nothing" end
    local api = auctionatorApi()
    if not api then
        if #wanted == 1 then
            local name = itemName(wanted[1].itemID)
            if name and blizzardSearch(name) then return true end
            return false, "failed"
        end
        return false, "no-auctionator"
    end
    withItemNames(wanted, function()
        local terms, skipped = Planner.AuctionatorTerms(wanted, itemName, searchable)
        if #terms == 0 then onDone(false, "failed", skipped) return end
        local ok = pcall(api.MultiSearchAdvanced, CALLER_ID, terms)
        onDone(ok, ok and nil or "failed", skipped)
    end)
    return true
end

-- La lista salvata di Auctionator: si prepara anche lontano dall'asta, e la
-- si ritrova nella scheda Shopping di Auctionator. Sostituisce la precedente
-- con lo stesso nome, che e' sempre e solo la nostra.
function ShoppingList:SaveAuctionatorList(materials, onDone)
    onDone = onDone or function() end
    local api = auctionatorApi()
    if not (api and type(api.CreateShoppingList) == "function" and type(api.ConvertToSearchString) == "function") then
        return false, "no-auctionator"
    end
    local wanted = Planner.SearchableMissing(materials, searchable)
    if #wanted == 0 then return false, "nothing" end
    withItemNames(wanted, function()
        local terms, skipped = Planner.AuctionatorTerms(wanted, itemName, searchable)
        local strings = {}
        for _, term in ipairs(terms) do
            local ok, text = pcall(api.ConvertToSearchString, CALLER_ID, term)
            if ok and type(text) == "string" then strings[#strings + 1] = text end
        end
        if #strings == 0 then onDone(false, "failed", skipped) return end
        local ok = pcall(api.CreateShoppingList, CALLER_ID, AUCTIONATOR_LIST_NAME, strings)
        onDone(ok, ok and nil or "failed", skipped, #strings)
    end)
    return true
end

function ShoppingList:GetTSMString(materials)
    return Planner.TSMString(materials, searchable)
end

-- ---------------------------------------------------------------- import

-- Le ricette tracciate nella finestra professioni di Blizzard. Una volta per
-- ricetta: una ricetta gia' in lista non si raddoppia a ogni import.
function ShoppingList:ImportTracked()
    local api = _G.C_TradeSkillUI
    if type(api) ~= "table" or type(api.GetRecipesTracked) ~= "function" then return 0, 0 end
    local added, unknown = 0, 0
    for _, isRecraft in ipairs({ false, true }) do
        local ok, ids = pcall(api.GetRecipesTracked, isRecraft)
        for _, recipeID in ipairs(ok and type(ids) == "table" and ids or {}) do
            local key = self:RecipeKeyFromSpell(recipeID)
            if not key then
                unknown = unknown + 1
            elseif self:CountCrafts(key) == 0 then
                self:Add(key, 1)
                added = added + 1
            end
        end
    end
    return added, unknown
end

-- La coda di craft di TSM, con le sue quantita'. Una ricetta gia' in lista
-- prende la quantita' piu' alta delle due, invece di sommarle: importare due
-- volte la stessa coda non deve raddoppiarla.
function ShoppingList:ImportTSMQueue()
    local api = _G.TSM_API
    if type(api) ~= "table" or type(api.CraftingQueueIterator) ~= "function" then return 0, 0 end
    local ok, iterator, state, start = pcall(api.CraftingQueueIterator)
    if not ok or type(iterator) ~= "function" then return 0, 0 end
    local added, unknown = 0, 0
    for _, recipeString, _, num in iterator, state, start do
        local spellID = type(recipeString) == "string" and tonumber(recipeString:match("^r:(%d+)")) or nil
        local key = self:RecipeKeyFromSpell(spellID)
        local crafts = Planner.PositiveInteger(num)
        if not key then
            unknown = unknown + 1
        elseif crafts > 0 then
            local entry = self:FindAny(key)
            if entry then
                if crafts > entry.qty then self:SetQuantity(entry, crafts) end
            else
                self:Add(key, crafts)
            end
            added = added + 1
        end
    end
    return added, unknown
end

-- ---------------------------------------------------------------- eventi

local function profile()
    return Addon.db and Addon.db.profile and Addon.db.profile.shopping or nil
end

function ShoppingList:OnEnable()
    -- Gli eventi d'asta cambiano da un client all'altro: registrati con la
    -- guardia, come fa Market, perche' uno sconosciuto fa fallire l'OnEnable.
    pcall(self.RegisterEvent, self, "AUCTION_HOUSE_SHOW", "OnAuctionHouseShow")
    pcall(self.RegisterEvent, self, "AUCTION_HOUSE_CLOSED", "OnAuctionHouseClosed")
    pcall(self.RegisterEvent, self, "BAG_UPDATE_DELAYED", "OnInventoryChanged")
    pcall(self.RegisterEvent, self, "GET_ITEM_INFO_RECEIVED", "OnInventoryChanged")
end

function ShoppingList:OnAuctionHouseShow()
    self.auctionHouseOpen = true
    local settings = profile()
    if settings and settings.openAtAuction ~= false and #self:GetEntries() > 0 then
        local frame = Addon.ShoppingListFrame
        if frame and frame.ShowAtAuction then frame:ShowAtAuction() end
    end
    self:SendMessage(CHANGED_MESSAGE, "auction-open")
end

function ShoppingList:OnAuctionHouseClosed()
    self.auctionHouseOpen = false
    local frame = Addon.ShoppingListFrame
    if frame and frame.HideAfterAuction then frame:HideAfterAuction() end
    self:SendMessage(CHANGED_MESSAGE, "auction-closed")
end

-- Le borse cambiano a raffica mentre si compra: un segnale solo per mezzo
-- secondo, e solo se c'e' qualcosa in lista da ricontare.
function ShoppingList:OnInventoryChanged()
    if #self:GetEntries() == 0 or self._inventoryTimer then return end
    self._inventoryTimer = self:ScheduleTimer(function()
        self._inventoryTimer = nil
        self:SendMessage(CHANGED_MESSAGE, "inventory")
    end, 0.5)
end
