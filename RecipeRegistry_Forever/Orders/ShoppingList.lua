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
--
-- Ogni riga ha anche chi la fa (crafter: un personaggio, io compreso, o nil se
-- non e' ancora deciso) e, per le righe ordinate a un altro, a chi va il
-- risultato (recipient, un mio alt) e quali materiali mette lui oltre ai
-- vincolati (supply[itemID] = true). Le righe nascono senza: sono la lista
-- della spesa della fase 1.
local function nonEmptyString(value)
    return type(value) == "string" and value ~= "" and value or nil
end

local function sanitizeSupply(supply)
    if type(supply) ~= "table" then return nil end
    local out
    for itemID, flag in pairs(supply) do
        local id = tonumber(itemID)
        if id and id > 0 and id == floor(id) and flag then
            out = out or {}
            out[id] = true
        end
    end
    return out
end

local function sanitizeEntry(entry)
    if type(entry) ~= "table" then return nil end
    local key = tonumber(entry.recipeKey)
    if not key or key == 0 or key ~= floor(key) then return nil end
    local qty = Planner.PositiveInteger(entry.qty)
    if qty <= 0 then return nil end
    return {
        recipeKey = key,
        profession = nonEmptyString(entry.profession),
        qty = min(qty, MAX_CRAFTS),
        addedAt = tonumber(entry.addedAt) or 0,
        crafter = nonEmptyString(entry.crafter),
        recipient = nonEmptyString(entry.recipient),
        supply = sanitizeSupply(entry.supply),
        -- I reagenti che l'artigiano fa da se' con i materiali che gli mando
        -- (SetReagentSource): stessa forma di supply.
        convert = sanitizeSupply(entry.convert),
        -- I reagenti di una riga mia che so fare ma che voglio comprare o
        -- portare (ToggleSelfCraft): senza, la parte che manca la si crafta.
        buy = sanitizeSupply(entry.buy),
        trade = entry.trade == true or nil,
        -- L'ordine con cui l'ho chiesta (Ask): finche' e' in corso la riga
        -- resta qui per i suoi materiali, e non si cambia (IsAsked).
        asked = nonEmptyString(entry.asked),
        -- Nella tabella per ricetta i suoi materiali sono chiusi sotto
        -- l'intestazione, che dice solo lo stato (ToggleCollapsed).
        collapsed = entry.collapsed == true or nil,
    }
end

-- ---------------------------------------------------------------- liste salvate

-- Una lista che si rifa' spesso, le pozioni del raid o la spesa della
-- settimana, salvata con un nome per rimetterla in lista con un clic
-- (l'utente, 27/12). Si salvano le righe con le loro scelte (artigiano,
-- consegna, chi mette cosa, craft o compro), non quanto manca: quello si
-- ricalcola ogni volta da borse, banca e alt. Sta in RecipeRegistryOrdersDB
-- come la lista, quindi vale per tutto l'account.
ShoppingList.MAX_SAVED = 12
ShoppingList.SAVED_NAME_MAX = 32

-- Il nome come lo scrive il giocatore, senza spazi in testa e in coda e
-- senza la barra, che nei testi di WoW apre un codice. nil se resta vuoto.
local function cleanListName(name)
    if type(name) ~= "string" then return nil end
    name = name:gsub("|", ""):gsub("^%s+", ""):gsub("%s+$", "")
    if name == "" then return nil end
    if #name > ShoppingList.SAVED_NAME_MAX then
        -- in byte, e mai a meta' di una lettera accentata
        local cut = ShoppingList.SAVED_NAME_MAX
        while cut > 0 do
            local nextByte = name:byte(cut + 1)
            if not nextByte or nextByte < 0x80 or nextByte >= 0xC0 then break end
            cut = cut - 1
        end
        name = name:sub(1, cut):gsub("%s+$", "")
    end
    return name
end
ShoppingList.CleanListName = cleanListName

-- Una riga da salvare: le scelte si', quando e' stata aggiunta e se era
-- chiusa no.
local function savedEntry(entry)
    local copy = sanitizeEntry(entry)
    if not copy then return nil end
    copy.addedAt, copy.collapsed, copy.asked = nil, nil, nil
    return copy
end

local function sanitizeSaved(saved)
    if type(saved) ~= "table" then return nil end
    local name = cleanListName(saved.name)
    if not name then return nil end
    local entries = {}
    for _, entry in ipairs(type(saved.entries) == "table" and saved.entries or {}) do
        local copy = savedEntry(entry)
        if copy then entries[#entries + 1] = copy end
    end
    if #entries == 0 then return nil end
    return { name = name, savedAt = tonumber(saved.savedAt) or 0, entries = entries }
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
    local saved, seen = {}, {}
    for _, list in ipairs(type(db.saved) == "table" and db.saved or {}) do
        local sane = sanitizeSaved(list)
        if sane and not seen[sane.name:lower()] and #saved < ShoppingList.MAX_SAVED then
            seen[sane.name:lower()] = true
            saved[#saved + 1] = sane
        end
    end
    db.saved = saved
    self.store = db
    return db
end

-- Le liste salvate, in ordine di nome.
function ShoppingList:GetSavedLists()
    local saved = (self.store or self:LoadStore()).saved
    local out = {}
    for _, list in ipairs(saved) do out[#out + 1] = list end
    table.sort(out, function(a, b) return a.name:lower() < b.name:lower() end)
    return out
end

function ShoppingList:FindSavedList(name)
    name = cleanListName(name)
    if not name then return nil end
    for index, list in ipairs((self.store or self:LoadStore()).saved) do
        if list.name:lower() == name:lower() then return list, index end
    end
    return nil
end

-- Salva la lista com'e' con quel nome; un nome che c'e' gia' si aggiorna.
-- Restituisce la lista salvata e "new" | "updated", o nil e il motivo:
-- "name", "empty", "full".
function ShoppingList:SaveList(name)
    name = cleanListName(name)
    if not name then return nil, "name" end
    local entries = {}
    for _, entry in ipairs(self:GetEntries()) do
        local copy = savedEntry(entry)
        if copy then entries[#entries + 1] = copy end
    end
    if #entries == 0 then return nil, "empty" end
    local db = self.store or self:LoadStore()
    local list = self:FindSavedList(name)
    local how = list and "updated" or "new"
    if not list then
        if #db.saved >= ShoppingList.MAX_SAVED then return nil, "full" end
        list = { name = name }
        db.saved[#db.saved + 1] = list
    end
    list.name, list.entries, list.savedAt = name, entries, time and time() or 0
    self:Changed("saved")
    return list, how
end

function ShoppingList:DeleteSavedList(name)
    local list, index = self:FindSavedList(name)
    if not list then return false end
    table.remove((self.store or self:LoadStore()).saved, index)
    self:Changed("saved")
    return true
end

-- Rimette in lista una lista salvata, aggiungendo: niente si toglie, niente si
-- spedisce. Una ricetta che c'e' gia' con lo stesso artigiano sale di quantita'
-- e tiene le scelte che ha. Un artigiano che non e' piu' fra chi la sa fare,
-- nel registro, si toglie: la riga torna senza artigiano, e con lui le scelte
-- che erano un accordo con lui (chi mette cosa, a chi va il risultato).
-- Restituisce { added, merged, unassigned } o nil se la lista non c'e'.
function ShoppingList:AddSavedList(name)
    local saved = self:FindSavedList(name)
    if not saved then return nil end
    local result = { added = 0, merged = 0, unassigned = 0 }
    local list = self:GetEntries()
    for _, stored in ipairs(saved.entries) do
        local entry = sanitizeEntry(stored)
        if entry then
            if entry.crafter then
                local known = false
                for _, row in ipairs(self:Crafters(entry.recipeKey)) do
                    if row.memberKey == entry.crafter then known = true break end
                end
                if not known then
                    entry.crafter, entry.recipient, entry.trade = nil, nil, nil
                    entry.supply, entry.convert, entry.buy = nil, nil, nil
                    result.unassigned = result.unassigned + 1
                end
            end
            local same
            for _, candidate in ipairs(list) do
                if candidate.recipeKey == entry.recipeKey and candidate.crafter == entry.crafter
                    and not self:IsAsked(candidate)
                    and (candidate.profession == nil or entry.profession == nil
                        or candidate.profession == entry.profession) then
                    same = candidate
                    break
                end
            end
            if same then
                same.qty = min(MAX_CRAFTS, same.qty + entry.qty)
                result.merged = result.merged + 1
            else
                entry.addedAt = time and time() or 0
                list[#list + 1] = entry
                result.added = result.added + 1
            end
        end
    end
    self:Changed("add-saved")
    return result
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

-- Una riga gia' chiesta con Ask non si trova: e' un accordo preso, e chi
-- cerca vuole una riga da cambiare.
function ShoppingList:Find(recipeKey, profession)
    recipeKey = tonumber(recipeKey)
    for index, entry in ipairs(self:GetEntries()) do
        if sameEntry(entry, recipeKey, profession) and not self:IsAsked(entry) then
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
        if entry.recipeKey == recipeKey and not self:IsAsked(entry) then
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
-- Una riga nuova la faccio io se la ricetta la conosco, altrimenti non ha
-- ancora un artigiano. Dal 23/12 la finestra non la usa piu': "+ List" sta
-- sulla riga del personaggio fra gli artigiani e passa da OrderFrom con me.
-- Resta per gli import, che aggiungono cose da fare e non ordini.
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
            addedAt = time and time() or 0, crafter = self:DefaultCrafter(recipeKey) })
        local list = self:GetEntries()
        list[#list + 1] = entry
    end
    self:Changed("add")
    return entry
end

-- "Order" accanto a un artigiano, o "+ List" accanto a me: la sua riga di
-- questa ricetta sale di crafts (1 se non detto); se non c'e', la riga della
-- ricetta ancora senza artigiano diventa sua cosi' com'e'; se non c'e' nemmeno
-- quella, una riga nuova da crafts. Nessun dialogo: si cambia dalla riga.
-- Restituisce la riga e "more" | "assigned" | "new".
function ShoppingList:OrderFrom(recipeKey, profession, crafter, crafts)
    recipeKey = tonumber(recipeKey)
    crafter = nonEmptyString(crafter)
    if not recipeKey or recipeKey == 0 or not crafter then return nil end
    crafts = Planner.PositiveInteger(crafts == nil and 1 or crafts)
    if crafts <= 0 then return nil end
    local entries = self:GetEntries()
    for _, entry in ipairs(entries) do
        -- Una riga gia' chiesta e' un accordo preso: di piu' e' una riga nuova,
        -- e il suo Ask chiede solo quella.
        if entry.recipeKey == recipeKey and entry.crafter == crafter and not self:IsAsked(entry) then
            entry.qty = min(MAX_CRAFTS, entry.qty + crafts)
            self:Changed("order")
            return entry, "more"
        end
    end
    for _, entry in ipairs(entries) do
        if entry.recipeKey == recipeKey and not entry.crafter then
            entry.crafter = crafter
            entry.profession = entry.profession or profession
            self:Changed("crafter")
            return entry, "assigned"
        end
    end
    local entry = sanitizeEntry({ recipeKey = recipeKey, profession = profession, qty = min(MAX_CRAFTS, crafts),
        crafter = crafter, addedAt = time and time() or 0 })
    entries[#entries + 1] = entry
    self:Changed("order")
    return entry, "new"
end

local function removeEntry(list, entry)
    for index = #list, 1, -1 do
        if list[index] == entry then
            table.remove(list, index)
            return true
        end
    end
    return false
end

-- Chi fa la riga; nil la lascia senza artigiano. Se la stessa ricetta ha gia'
-- una riga di quell'artigiano, le due diventano una e resta quella. Restituisce
-- la riga che rimane.
function ShoppingList:SetCrafter(entry, crafter)
    if not entry then return nil end
    crafter = nonEmptyString(crafter)
    if entry.crafter == crafter or self:IsAsked(entry) then return entry end
    entry.asked = nil
    for _, other in ipairs(self:GetEntries()) do
        if other ~= entry and other.recipeKey == entry.recipeKey and other.crafter == crafter
            and not self:IsAsked(other)
            and (other.profession == nil or entry.profession == nil or other.profession == entry.profession) then
            other.qty = min(MAX_CRAFTS, other.qty + entry.qty)
            removeEntry(self:GetEntries(), entry)
            self:Changed("crafter")
            return other
        end
    end
    entry.crafter = crafter
    -- Far fare un reagente e' un accordo con quell'artigiano: con un altro si
    -- ricomincia dal reagente.
    entry.convert = nil
    self:Changed("crafter")
    return entry
end

-- Dove va il risultato di una riga ordinata: recipient nil e' a me, un nome e'
-- un mio alt; trade e' la consegna di persona, con lo scambio, e allora non va
-- a nessun alt. Chi mette quali materiali e' SetReagentSource. Fino al 26/12
-- faceva tutte e due le cose la finestra Details, tolta perche' la lista aveva
-- gia' tutto il resto.
function ShoppingList:SetDelivery(entry, recipient, trade)
    if not entry or self:IsAsked(entry) then return false end
    trade = trade == true
    entry.trade = trade or nil
    entry.recipient = not trade and nonEmptyString(recipient) or nil
    self:Changed("details")
    return true
end

-- I miei alt a cui puo' andare il risultato di una riga: stesso reame e
-- fazione, gia' entrati in gioco con l'addon, e non l'artigiano stesso.
function ShoppingList:DeliveryAlts(entry)
    local Store, Data = Addon.OrderStore, Addon.Data
    if not (Store and Store.Alts) then return {} end
    local me = Data and Data.GetPlayerKey and Data:GetPlayerKey() or nil
    local realm = _G.GetRealmName and _G.GetRealmName() or ""
    local faction = _G.UnitFactionGroup and _G.UnitFactionGroup("player") or ""
    local out = {}
    for _, key in ipairs(Store:Alts(me, realm, faction)) do
        if not (entry and key == entry.crafter) then out[#out + 1] = key end
    end
    return out
end

-- Le righe diventate ordini escono dalla lista.
function ShoppingList:TakeRows(entries)
    local list, changed = self:GetEntries(), false
    for _, entry in ipairs(entries or {}) do
        if removeEntry(list, entry) then changed = true end
    end
    if changed then self:Changed("ordered") end
    return changed
end

-- Un ordine annullato prima di partire torna in lista: le sue ricette, con lo
-- stesso artigiano e la stessa consegna, sulla riga che hanno gia' o su una
-- nuova.
function ShoppingList:ReturnOrder(order)
    if type(order) ~= "table" or type(order.lines) ~= "table" then return false end
    local crafter = nonEmptyString(order.crafter)
    local supply
    for itemID in pairs(order.crafterSupplies or {}) do
        if not self.IsBoundItem(itemID) then
            supply = supply or {}
            supply[itemID] = true
        end
    end
    -- Le righe "part" erano reagenti che l'artigiano faceva: tornano come
    -- scelta sulle righe, non come righe a se'. La chiave di una ricetta che
    -- produce un oggetto e' l'oggetto.
    local convert
    for _, line in ipairs(order.lines) do
        local itemID = tonumber(line.recipeKey)
        if line.part and itemID and itemID > 0 then
            convert = convert or {}
            convert[itemID] = true
        end
    end
    local list, changed = self:GetEntries(), false
    for _, line in ipairs(order.lines) do
        local recipeKey, qty = tonumber(line.recipeKey), Planner.PositiveInteger(line.qty)
        if recipeKey and qty > 0 and not line.part then
            local entry
            for _, candidate in ipairs(list) do
                if candidate.recipeKey == recipeKey and candidate.crafter == crafter
                    and not self:IsAsked(candidate) then
                    entry = candidate
                    break
                end
            end
            if entry then
                entry.qty = min(MAX_CRAFTS, entry.qty + qty)
                for itemID in pairs(convert or {}) do
                    entry.convert = entry.convert or {}
                    entry.convert[itemID] = true
                end
            else
                list[#list + 1] = sanitizeEntry({ recipeKey = recipeKey, qty = qty, crafter = crafter,
                    recipient = order.recipient, supply = supply, convert = convert, trade = order.mode == "trade",
                    addedAt = time and time() or 0 })
            end
            changed = true
        end
    end
    if changed then self:Changed("returned") end
    return changed
end

-- Zero toglie la voce: una ricetta da fare zero volte non e' in lista.
function ShoppingList:SetQuantity(entry, qty)
    if not entry or self:IsAsked(entry) then return false end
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

-- Le righe chieste con Ask restano, come gli ordini partiti: l'artigiano ha
-- detto di si', o ci sta pensando. Le toglie la loro x.
function ShoppingList:Clear()
    local list = self:GetEntries()
    if #list == 0 then return false end
    for index = #list, 1, -1 do
        if not self:IsAsked(list[index]) then table.remove(list, index) end
    end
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

-- Come mi chiama Syndicator (Core/Utilities.lua e Tracking/Initialize.lua).
-- Con i nomi unici nella regione, come su Forever, UnitName da' nome e cognome
-- come due valori: Syndicator li unisce ("Kaedros Davian") e al posto del
-- reame mette il regolamento ("PvE"). Il solo nome ("Kaedros") non combaciava
-- con nessuna riga, e la banca del personaggio contava anche fra gli alt
-- (l'utente, 27/12: 6 Mooncloth in banca, 2 "sugli alt" che erano da comprare).
local function regionalNames()
    local enabled = _G.RegionalUniqueNamesEnabled
    if type(enabled) ~= "function" then return false end
    local ok, on = pcall(enabled)
    return ok and on == true
end

local function playerIdentity()
    if not regionalNames() then
        local name = _G.UnitName and _G.UnitName("player") or nil
        local realm = _G.GetNormalizedRealmName and _G.GetNormalizedRealmName() or nil
        return name, realm
    end
    local name, surname = _G.UnitName("player")
    local consts = _G.Constants and _G.Constants.CharacterNameSeparatorConsts
    local separator = consts and consts.CHARACTERNAME_SURNAME_SEPARATOR or " "
    if type(name) == "string" and type(surname) == "string" and surname ~= "" then
        name = name .. separator .. surname
    end
    -- Il nome basta: e' unico nella regione, e la riga non ha il reame vero.
    return name, nil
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

-- ---------------------------------------------------------------- chi fa la riga

function ShoppingList:PlayerKey()
    local d = Addon.Data
    return d and d.GetPlayerKey and d:GetPlayerKey() or nil
end

-- "me", "guild" (un altro: un compagno o un mio alt, per la posta e' uguale)
-- o "none" (ancora da decidere: conta solo per la spesa).
function ShoppingList:CrafterKind(entry)
    if not (entry and entry.crafter) then return "none" end
    if entry.crafter == self:PlayerKey() then return "me" end
    return "guild"
end

-- Chi conosce la ricetta, dal registro: { { memberKey, online, profession } }.
function ShoppingList:Crafters(recipeKey)
    local d = Addon.Data
    if not (d and d.GetRecipeCrafters) then return {} end
    local ok, rows = pcall(d.GetRecipeCrafters, d, recipeKey)
    return ok and type(rows) == "table" and rows or {}
end

function ShoppingList:DefaultCrafter(recipeKey)
    local me = self:PlayerKey()
    if not me then return nil end
    for _, row in ipairs(self:Crafters(recipeKey)) do
        if row.memberKey == me then return me end
    end
    return nil
end

-- Una ricetta il cui risultato e' vincolato a chi la fa non torna per posta:
-- il registro lo sa gia' (GetRecipeRequestability, lo stesso controllo di Ask).
function ShoppingList:CanOrder(recipeKey)
    local d = Addon.Data
    if not (d and d.GetRecipeRequestability) then return true end
    local ok, can, reason = pcall(d.GetRecipeRequestability, d, recipeKey, nil)
    if ok and can == false and reason ~= "current-player" then return false, reason end
    return true
end

-- Una ricetta che non produce un oggetto (un incantamento) non viaggia per
-- posta: si consegna di persona, con uno scambio.
function ShoppingList:NeedsTrade(entry)
    local d = Addon.Data
    if not (d and d.GetRecipeDisplayInfo) then return false end
    local ok, info = pcall(d.GetRecipeDisplayInfo, d, entry.recipeKey, entry.profession)
    return ok and type(info) == "table" and (not info.createdItemID or info.directEnchant) and true or false
end

-- ---------------------------------------------------------------- Ask

-- I craft messi per un compagno online si chiedono con un sussurro invece che
-- con una busta (Orders/OrderAsk.lua): prima la risposta, poi i materiali. Le
-- righe chieste restano in lista, perche' i materiali sono ancora da prendere,
-- e si ricordano l'ordine in entry.asked.
--
-- L'ordine di una riga e a che punto e': "asked", "accepted", "declined" (la
-- riga e' di nuovo libera, e lo dice), o nil se non e' stata chiesta o e' finita.
function ShoppingList:AskPhase(entry)
    local Store = Addon.OrderStore
    if not (entry and entry.asked and Store and Store.GetOrder) then return nil end
    local order = Store:GetOrder(entry.asked)
    if not order then return nil end
    if order.status == "asked" or order.status == "accepted" then return order.status, order end
    if order.status == "closed" and order.closedFrom == "declined" then return "declined", order end
    return nil
end

function ShoppingList:IsAsked(entry)
    local phase = self:AskPhase(entry)
    return phase == "asked" or phase == "accepted"
end

-- Le righe di un ordine chiesto con Ask.
function ShoppingList:AskedRows(orderKey)
    local out = {}
    for _, entry in ipairs(self:GetEntries()) do
        if entry.asked == orderKey then out[#out + 1] = entry end
    end
    return out
end

-- La richiesta e' stata ritirata: le righe tornano come prima di chiedere.
-- Restituisce quante.
function ShoppingList:UnlinkAsk(orderKey)
    local rows = self:AskedRows(orderKey)
    for _, entry in ipairs(rows) do entry.asked = nil end
    if #rows > 0 then self:Changed("asked") end
    return #rows
end

-- Le righe da chiedere a un artigiano in una volta sola, nella forma di
-- Planner.GroupOrders: tutti i suoi craft non ancora chiesti, che facciano un
-- oggetto o no (l'utente, 29/12: "si potrebbe estendere a tutti gli ask"). I
-- materiali non devono esserci gia': prima si chiede, poi si raccolgono. Il
-- modo e' uno solo, cosi' finiscono in un ordine solo; inPerson dice quali
-- righe si possono solo dare a mano.
function ShoppingList:AskRows(crafter)
    local out = {}
    for _, entry in ipairs(self:GetEntries()) do
        if entry.crafter == crafter and self:CrafterKind(entry) == "guild" and not self:IsAsked(entry) then
            local plan = self:OrderPlan(entry)
            if not (plan.unresolved or plan.blocked or plan.bindUnknown) then
                out[#out + 1] = { entry = entry, crafter = crafter, recipient = plan.recipient, mode = "ask",
                    inPerson = plan.mode == "trade", recipeKey = entry.recipeKey, qty = entry.qty,
                    send = plan.send, supplies = plan.supplies, parts = plan.parts }
            end
        end
    end
    return out
end

-- In borsa, borsa dei reagenti compresa, senza la banca: da li' partono i
-- materiali di un ordine e da li' si crafta.
local function bagCount(itemID)
    local api = _G.C_Item
    if api and type(api.GetItemCount) == "function" then
        local ok, count = pcall(api.GetItemCount, itemID)
        if ok then return tonumber(count) or 0 end
    end
    if type(_G.GetItemCount) == "function" then
        local ok, count = pcall(_G.GetItemCount, itemID)
        if ok then return tonumber(count) or 0 end
    end
    return 0
end
ShoppingList.BagCount = bagCount

-- In banca: borse e banca meno le borse.
local function bankCount(itemID)
    return max(0, ownCount(itemID) - bagCount(itemID))
end

-- Di un oggetto che il client non conosce ancora non si sa se e' vincolato: lo
-- si chiede al server, e GET_ITEM_INFO_RECEIVED rifa' la lista.
local function requestItemData(itemID)
    local item = _G.C_Item
    if item and type(item.RequestLoadItemDataByID) == "function" then
        pcall(item.RequestLoadItemDataByID, itemID)
    end
end
ShoppingList.RequestItemData = requestItemData

-- La ricetta con cui l'artigiano della riga fa un reagente, se la sa, o nil.
-- La chiave del registro di una ricetta che produce un oggetto e' l'oggetto
-- (RecipeKeyFromSpell), quindi il reagente e' gia' la chiave da cercare. Solo
-- lo stesso artigiano: farlo fare a un altro vorrebbe dire una busta che
-- aspetta un'altra persona, e l'utente l'ha escluso (26/12). Su una riga mia
-- l'artigiano sono io (SelfParts).
function ShoppingList:ReagentRecipe(entry, itemID)
    itemID = tonumber(itemID)
    if not (itemID and itemID > 0 and entry) then return nil end
    local kind = self:CrafterKind(entry)
    if kind ~= "guild" and kind ~= "me" then return nil end
    local recipe = self:ResolveRecipe({ recipeKey = itemID })
    if not recipe or tonumber(recipe.createdItemID) ~= itemID then return nil end
    -- Un livello solo, e mai la ricetta della riga stessa.
    local own = self:ResolveRecipe(entry)
    if own and tonumber(own.createdItemID) == itemID then return nil end
    for _, row in ipairs(self:Crafters(itemID)) do
        if row.memberKey == entry.crafter then return recipe end
    end
    return nil
end

-- La scomposizione di una riga mia: per ogni reagente della ricetta, quanto
-- ne prendo dalle borse (keep) e, se so farlo e non l'ho escluso (entry.buy),
-- il craft per la parte che manca. uses: quanto prende dalle borse, per le
-- righe dopo. Le borse si dividono fra le righe mie in ordine di lista; quello
-- che spedisco a un compagno non entra nel conto (un'approssimazione).
function ShoppingList:SelfBreakdown(entry, used)
    local parts, uses = {}, {}
    if self:CrafterKind(entry) ~= "me" then return parts, uses end
    local recipe = self:ResolveRecipe(entry)
    if not recipe then return parts, uses end
    for _, reagent in ipairs(recipe.reagents or {}) do
        local itemID = tonumber(reagent.itemID)
        local need = Planner.PositiveInteger(reagent.count or 1) * Planner.PositiveInteger(entry.qty)
        if itemID and need > 0 then
            local have = max(0, bagCount(itemID) - (used[itemID] or 0))
            local keep = min(need, have)
            local sub = need > keep and not (entry.buy and entry.buy[itemID]) and self:ReagentRecipe(entry, itemID)
            if sub then
                local crafts, base = Planner.ConvertReagent(need - keep, sub)
                parts[#parts + 1] = { recipeKey = itemID, qty = crafts, itemID = itemID, need = need - keep,
                    base = base, self = true }
                uses[itemID] = (uses[itemID] or 0) + keep
            else
                uses[itemID] = (uses[itemID] or 0) + need
            end
        end
    end
    return parts, uses
end

-- I reagenti che crafto io per una riga mia, prima della ricetta: la parte
-- che manca nelle borse di quelli che so fare (l'utente, 27/12: "il break down
-- dei bolt serve per il self tracking se il personaggio conosce la ricetta").
-- Si fa da solo; un clic sul reagente lo spegne (ToggleSelfCraft). Ogni parte
-- come in OrderPlan: { recipeKey, qty = craft, itemID, need, base, self }.
function ShoppingList:SelfParts(entry)
    if not entry or self:CrafterKind(entry) ~= "me" then return {} end
    local used = {}
    for _, other in ipairs(self:GetEntries()) do
        local parts, uses = self:SelfBreakdown(other, used)
        if other == entry then return parts end
        for itemID, n in pairs(uses) do used[itemID] = (used[itemID] or 0) + n end
    end
    return {}
end

-- Spegne o riaccende la scomposizione di un reagente su una riga mia.
-- Restituisce true e "craft" o "buy", o false e il motivo: not-mine, unknown.
function ShoppingList:ToggleSelfCraft(entry, itemID)
    itemID = tonumber(itemID)
    if not (entry and itemID) or self:CrafterKind(entry) ~= "me" then return false, "not-mine" end
    if not self:ReagentRecipe(entry, itemID) then return false, "unknown" end
    local buy = entry.buy or {}
    buy[itemID] = not buy[itemID] or nil
    entry.buy = next(buy) and buy or nil
    self:Changed("details")
    return true, buy[itemID] and "buy" or "craft"
end

-- Chiude o riapre i materiali di una riga nella tabella per ricetta: con
-- tante ricette in lista la tabella diventa lunga (l'utente, 27/12). true se
-- ora e' chiusa.
function ShoppingList:ToggleCollapsed(entry)
    if type(entry) ~= "table" then return nil end
    entry.collapsed = not entry.collapsed or nil
    self:Changed("details")
    return entry.collapsed == true
end

-- Quello che serve per mandare la riga al suo artigiano: { send, supplies,
-- parts, mode, recipient } e, se non si puo' ancora, perche' (unresolved,
-- blocked, bindUnknown). I vincolati li mette sempre l'artigiano, e cosi'
-- quelli che la riga gli lascia nella colonna By o in Details.
--
-- parts sono i reagenti che l'artigiano fa da se' (entry.convert): { recipeKey,
-- qty = i suoi craft, itemID, need = i pezzi che servono, base = { { itemID,
-- amount } } }. Il reagente sparisce dal conto, e al suo posto entrano i suoi
-- materiali di base, per tutta la quantita'. Se l'artigiano non sa piu' la
-- ricetta, la scelta non vale e il reagente si manda come prima.
--
-- given: di una riga chiesta con Ask, quello che all'artigiano ho gia' dato in
-- uno scambio (OrderAsk:AddGiven). Non e' piu' da avere, e send non lo conta.
function ShoppingList:OrderPlan(entry)
    local plan = self:WholePlan(entry)
    local given = self:GivenShare(entry, plan)
    if given then
        plan.given = given
        for itemID, count in pairs(given) do
            local left = plan.send[itemID] - count
            plan.send[itemID] = left > 0 and left or nil
        end
    end
    return plan
end

-- La parte di quello che ho dato che tocca a questa riga: le righe chieste
-- insieme se lo dividono nell'ordine della lista. nil se niente.
function ShoppingList:GivenShare(entry, plan)
    local _, order = self:AskPhase(entry)
    if not (order and next(order.given or {}) and self:IsAsked(entry)) then return nil end
    local left = {}
    for itemID, count in pairs(order.given) do left[itemID] = count end
    for _, row in ipairs(self:AskedRows(order.key)) do
        local share = {}
        for itemID, count in pairs((row == entry and plan or self:WholePlan(row)).send) do
            local n = min(count, left[itemID] or 0)
            if n > 0 then
                share[itemID] = n
                left[itemID] = left[itemID] - n
            end
        end
        if row == entry then return next(share) and share or nil end
    end
    return nil
end

-- Il piano per intero, senza togliere quello che e' gia' dato.
function ShoppingList:WholePlan(entry)
    local plan = { send = {}, supplies = {}, parts = {},
        mode = (entry.trade or self:NeedsTrade(entry)) and "trade" or "mail" }
    plan.recipient = plan.mode == "mail" and entry.recipient or nil
    local can, reason = self:CanOrder(entry.recipeKey)
    if not can then plan.blocked = reason end
    local recipe = self:ResolveRecipe(entry)
    if not recipe then
        plan.unresolved = true
        return plan
    end
    local function add(itemID, amount)
        local bound, known = isBound(itemID)
        if not known then
            plan.bindUnknown = true
            requestItemData(itemID)
        end
        if bound or (entry.supply and entry.supply[itemID]) then
            plan.supplies[itemID] = true
        else
            plan.send[itemID] = (plan.send[itemID] or 0) + amount
        end
    end
    for _, reagent in ipairs(recipe.reagents or {}) do
        local itemID = tonumber(reagent.itemID)
        local amount = Planner.PositiveInteger(reagent.count or 1) * entry.qty
        if itemID and amount > 0 then
            local sub = entry.convert and entry.convert[itemID] and self:ReagentRecipe(entry, itemID)
            if sub then
                local crafts, base = Planner.ConvertReagent(amount, sub)
                plan.parts[#plan.parts + 1] = { recipeKey = itemID, qty = crafts, itemID = itemID,
                    need = amount, base = base }
                for _, piece in ipairs(base) do add(piece.itemID, piece.amount) end
            else
                add(itemID, amount)
            end
        end
    end
    return plan
end

-- Quello che la riga prende dalle mie borse e dalla mia spesa: tutto, se la
-- faccio io o se non ha artigiano; se la fa un altro, solo quello che gli
-- mando. Quello che mette lui va in supplied, che non conta (la tabella per
-- ricetta lo mostra, Planner.GroupByRecipe).
--
-- Un reagente che fa l'artigiano non c'e': ci sono i suoi materiali di base,
-- con total (la quantita' intera, ShoppingPlanner) e via (il reagente), e il
-- reagente sta in parts.
function ShoppingList:ResolveForMe(entry)
    local recipe = self:ResolveRecipe(entry)
    if not recipe then return nil end
    local kind = self:CrafterKind(entry)
    if kind == "me" then return self:ResolveSelf(entry, recipe) end
    if kind ~= "guild" then return recipe end
    local plan = self:OrderPlan(entry)
    local reagents, supplied, converted = {}, {}, {}
    for _, part in ipairs(plan.parts) do converted[part.itemID] = true end
    for _, reagent in ipairs(recipe.reagents or {}) do
        local itemID = tonumber(reagent.itemID)
        if itemID and converted[itemID] then
            -- lo fa l'artigiano: al suo posto, sotto, i materiali di base
        elseif itemID and plan.supplies[itemID] then
            supplied[#supplied + 1] = reagent
        elseif itemID then
            reagents[#reagents + 1] = reagent
        end
    end
    for _, part in ipairs(plan.parts) do
        for _, piece in ipairs(part.base) do
            local reagent = { itemID = piece.itemID, total = piece.amount, via = part.itemID }
            if plan.supplies[piece.itemID] then
                supplied[#supplied + 1] = reagent
            else
                reagents[#reagents + 1] = reagent
            end
        end
    end
    if plan.given then
        local left, rest = {}, {}
        for itemID, count in pairs(plan.given) do left[itemID] = count end
        for _, reagent in ipairs(reagents) do
            local itemID = tonumber(reagent.itemID)
            local amount = reagent.total or Planner.PositiveInteger(reagent.count or 1) * entry.qty
            local n = min(amount, left[itemID] or 0)
            if n > 0 then left[itemID] = left[itemID] - n end
            if amount > n then rest[#rest + 1] = { itemID = itemID, total = amount - n, via = reagent.via } end
        end
        reagents = rest
    end
    return { reagents = reagents, supplied = supplied, parts = plan.parts, label = recipe.label }
end

-- Una riga mia con la sua scomposizione (SelfParts): del reagente che crafto
-- resta quello che ho in borsa, e al posto del resto ci sono i suoi materiali
-- di base, con via. Senza scomposizione, la ricetta com'e'.
function ShoppingList:ResolveSelf(entry, recipe)
    local parts = self:SelfParts(entry)
    if #parts == 0 then return recipe end
    local cut = {}
    for _, part in ipairs(parts) do cut[part.itemID] = part.need end
    local reagents = {}
    for _, reagent in ipairs(recipe.reagents or {}) do
        local itemID = tonumber(reagent.itemID)
        if itemID and cut[itemID] then
            local total = Planner.PositiveInteger(reagent.count or 1) * Planner.PositiveInteger(entry.qty) - cut[itemID]
            if total > 0 then reagents[#reagents + 1] = { itemID = itemID, total = total } end
        elseif itemID then
            reagents[#reagents + 1] = reagent
        end
    end
    for _, part in ipairs(parts) do
        for _, piece in ipairs(part.base) do
            reagents[#reagents + 1] = { itemID = piece.itemID, total = piece.amount, via = part.itemID }
        end
    end
    local out = {}
    for key, value in pairs(recipe) do out[key] = value end
    out.reagents, out.supplied, out.parts = reagents, {}, parts
    return out
end

-- Chi mette un materiale di una riga per un compagno: io, che lo spedisco con
-- l'ordine, o l'artigiano, che usa il suo. Si sceglie dalla colonna By della
-- tabella per ricetta; prima stava solo in Details, in fondo al menu
-- dell'artigiano, e in prova non lo si trovava (26/12). Un vincolato lo mette
-- sempre l'artigiano: non si spedisce. Restituisce true e "me" o "crafter".
function ShoppingList:ToggleSupply(entry, itemID)
    itemID = tonumber(itemID)
    if not (entry and itemID) or self:CrafterKind(entry) ~= "guild" then return false, "not-guild" end
    if isBound(itemID) then return false, "bound" end
    local supply = entry.supply or {}
    return self:SetReagentSource(entry, itemID, supply[itemID] and "me" or "crafter")
end

-- Chi da' un reagente di una riga per un compagno: "me" (lo mando io),
-- "crafter" (lo mette lui) o "crafts" (lo fa lui, con i materiali di base che
-- gli mando; solo se sa la ricetta, ReagentRecipe). La scelta e' del
-- committente, reagente per reagente (l'utente, 26/12).
function ShoppingList:ReagentSource(entry, itemID)
    itemID = tonumber(itemID)
    if entry and entry.convert and entry.convert[itemID] and self:ReagentRecipe(entry, itemID) then
        return "crafts"
    end
    if isBound(itemID) or (entry and entry.supply and entry.supply[itemID]) then return "crafter" end
    return "me"
end

-- Cambia quella scelta. Restituisce true e la scelta, o false e il motivo:
-- not-guild, invalid, bound, unknown (l'artigiano non la sa fare).
function ShoppingList:SetReagentSource(entry, itemID, who)
    itemID = tonumber(itemID)
    if not (entry and itemID) or self:CrafterKind(entry) ~= "guild" then return false, "not-guild" end
    if who ~= "me" and who ~= "crafter" and who ~= "crafts" then return false, "invalid" end
    if self:IsAsked(entry) then return false, "asked" end
    if isBound(itemID) then return false, "bound" end
    if who == "crafts" and not self:ReagentRecipe(entry, itemID) then return false, "unknown" end
    local supply, convert = entry.supply or {}, entry.convert or {}
    supply[itemID] = who == "crafter" or nil
    convert[itemID] = who == "crafts" or nil
    entry.supply = next(supply) and supply or nil
    entry.convert = next(convert) and convert or nil
    self:Changed("details")
    return true, who
end

-- Quello che serve per mostrare un oggetto fuori dalla tabella dei materiali.
function ShoppingList:DescribeItem(itemID)
    local name, link, quality, _, _, _, _, _, _, icon = itemInfo(itemID)
    return { itemID = itemID, name = name, link = link, quality = quality,
        icon = icon or itemIcon(itemID), bound = (isBound(itemID)) }
end

-- Lo stato di ogni riga, nell'ordine della lista: { entry, kind, ready,
-- missing = { [itemID] = n }, reason, plan }. reason dice perche' non e'
-- pronta: "choose-crafter", "unknown-recipe", "not-orderable", "checking"
-- (il vincolo di un materiale non e' ancora noto), "missing". Le righe mie e
-- quelle dei compagni si dividono le borse in ordine di lista
-- (Planner.AllocateBags): le une per craftare, le altre per spedire.
function ShoppingList:RowStates()
    local states, rows, owners = {}, {}, {}
    for index, entry in ipairs(self:GetEntries()) do
        local kind = self:CrafterKind(entry)
        local state = { entry = entry, kind = kind }
        states[index] = state
        local uses
        if kind == "none" then
            state.reason = "choose-crafter"
        elseif kind == "guild" then
            local plan = self:OrderPlan(entry)
            state.plan = plan
            if plan.unresolved then
                state.reason = "unknown-recipe"
            elseif plan.blocked then
                state.reason = "not-orderable"
            elseif plan.bindUnknown then
                state.reason = "checking"
            else
                uses = plan.send
            end
        else
            -- Una riga mia conta con la sua scomposizione: e' pronta quando in
            -- borsa ci sono i materiali di base dei reagenti da craftare.
            local recipe = kind == "me" and self:ResolveForMe(entry) or self:ResolveRecipe(entry)
            if not recipe then
                state.reason = "unknown-recipe"
            else
                uses = {}
                state.parts = recipe.parts
                for _, reagent in ipairs(recipe.reagents or {}) do
                    local itemID = tonumber(reagent.itemID)
                    local amount = reagent.total ~= nil and Planner.PositiveInteger(reagent.total)
                        or Planner.PositiveInteger(reagent.count or 1) * entry.qty
                    if itemID and amount > 0 then uses[itemID] = (uses[itemID] or 0) + amount end
                end
            end
        end
        if uses then
            rows[#rows + 1] = { uses = uses }
            owners[#rows] = state
        end
    end
    for index, result in ipairs(Planner.AllocateBags(rows, bagCount)) do
        local state = owners[index]
        state.ready, state.missing = result.ready, result.missing
        if not result.ready then state.reason = "missing" end
    end
    for _, state in ipairs(states) do
        if state.kind == "guild" then
            state.phase, state.order = self:AskPhase(state.entry)
            state.inPerson = self:NeedsTrade(state.entry)
        end
    end
    return states
end

-- Le righe per i compagni che possono partire adesso, nella forma di
-- Planner.GroupOrders.
-- only: una riga sola (il suo Send); nil, tutte quelle pronte.
function ShoppingList:ReadyOrderRows(only)
    local out = {}
    for _, state in ipairs(self:RowStates()) do
        -- Una riga chiesta con Ask ha gia' il suo ordine (OrderAsk:QueueMaterials).
        if state.kind == "guild" and state.ready and not self:IsAsked(state.entry)
            and (only == nil or state.entry == only) then
            local entry, plan = state.entry, state.plan
            out[#out + 1] = { entry = entry, crafter = entry.crafter, recipient = plan.recipient, mode = plan.mode,
                recipeKey = entry.recipeKey, qty = entry.qty, send = plan.send, supplies = plan.supplies,
                parts = plan.parts }
        end
    end
    return out
end

-- ---------------------------------------------------------------- il conto

-- Nome, icona, vincolo e prezzo di ogni materiale, per la tabella.
local function describeMaterials(materials)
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
    return materials
end

function ShoppingList:GetMaterials()
    local materials, unresolved = Planner.Aggregate(self:GetEntries(), function(entry)
        return self:ResolveForMe(entry)
    end)
    local altSource = self:GetAltSource()
    Planner.ApplyInventory(materials, {
        bags = bagCount,
        bank = bankCount,
        alts = altSource and function(itemID) return self:GetAltCount(itemID) end or nil,
    })
    describeMaterials(materials)
    self._needByItem = Planner.NeedByItem(materials)
    return materials, unresolved, altSource
end

-- Gli ordini ricevuti ancora da craftare, una riga per ricetta con i craft che
-- mancano: { recipeKey, qty, order }. La forma delle voci della lista, per
-- fare il conto con Planner.Aggregate.
local function workingOrderRows()
    local Store = Addon.OrderStore
    local rows = {}
    if not (Store and Store.List) then return rows end
    for _, order in ipairs(Store:List("in", true)) do
        if Store.WORKING[order.status] then
            local seen = {}
            for _, line in ipairs(order.lines or {}) do
                local recipeKey = tonumber(line.recipeKey)
                if recipeKey and not seen[recipeKey] then
                    seen[recipeKey] = true
                    local remaining = Store:Remaining(order, recipeKey)
                    if remaining > 0 then
                        rows[#rows + 1] = { recipeKey = recipeKey, qty = remaining, order = order }
                    end
                end
            end
        end
    end
    return rows
end

-- I materiali che metto io negli ordini ricevuti, per i craft che mancano: quelli
-- che il committente mi ha lasciato, vincolati compresi (crafterSupplies). Il
-- resto lo manda lui, e arriva per posta.
--
-- Stanno nella scheda For others, separati da My list anche nel conto
-- (l'utente, 26/12): qui non entrano le righe della lista. La borsa pero' qui
-- non conta per intero: quello che i committenti hanno mandato per i loro
-- craft e' loro (Crafting:Reserved). Prima la fiala arrivata per un ordine
-- contava come fiala mia per un altro (27/12). Sono per lo piu' vincolati o da
-- venditore: la tabella dice quanti ne servono, quanti ce ne sono in borsa e
-- da dove vengono. Ogni materiale ha uses = { { entry = { recipeKey, qty,
-- order }, amount } }, per il tooltip.
function ShoppingList:GetCrafterMaterials()
    local materials, unresolved = Planner.Aggregate(workingOrderRows(), function(row)
        local supplies = row.order.crafterSupplies or {}
        if not next(supplies) then return { reagents = {} } end
        local recipe = self:ResolveRecipe(row)
        if not recipe then return nil end
        local reagents = {}
        for _, reagent in ipairs(recipe.reagents or {}) do
            if supplies[tonumber(reagent.itemID)] then reagents[#reagents + 1] = reagent end
        end
        return { reagents = reagents }
    end)
    local crafting = Addon.Crafting
    local bags = bagCount
    if crafting and crafting.FreeCount then
        local reserved = crafting:Reserved()
        bags = function(itemID) return crafting:FreeCount(itemID, nil, reserved) end
    end
    Planner.ApplyInventory(materials, { bags = bags, bank = bankCount })
    describeMaterials(materials)
    return materials, unresolved
end

-- C'e' qualcosa da craftare per un compagno: le borse contano anche per lui.
function ShoppingList:HasWorkingOrders()
    return #workingOrderRows() > 0
end

-- I materiali ricetta per ricetta (Planner.GroupByRecipe), con la stessa
-- borsa, banca e alt di GetMaterials.
function ShoppingList:GetMaterialGroups()
    local altSource = self:GetAltSource()
    return Planner.GroupByRecipe(self:GetEntries(), function(entry)
        return self:ResolveForMe(entry)
    end, {
        bags = bagCount,
        bank = bankCount,
        alts = altSource and function(itemID) return self:GetAltCount(itemID) end or nil,
    })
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
            return self:ResolveForMe(entry)
        end)
        self._needByItem = Planner.NeedByItem(materials)
    end
    local need = self._needByItem[itemID]
    if not need then return nil end
    -- Come nella tabella: conta la borsa, non la banca ne' gli alt
    -- (Planner.ApplyInventory).
    return need, max(0, need - bagCount(itemID))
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

-- TSM non ha una funzione pubblica per cercare, ma si aggancia a
-- HandleModifiedItemClick: un link che gli arriva senza tasti premuti, che
-- Blizzard lascia passare, apre nella sua asta la ricerca di quell'oggetto.
-- Dice true solo se TSM l'ha presa.
local function tsmSearch(itemID)
    local _, link = itemInfo(itemID)
    if not link or type(_G.HandleModifiedItemClick) ~= "function" then return false end
    local ok, handled = pcall(_G.HandleModifiedItemClick, link)
    return ok and handled == true
end

-- Cerca all'asta gli oggetti dati, con le quantita' che mancano.
-- Restituisce true, o false e il motivo: "closed" (asta chiusa), "tsm-ui"
-- (a schermo c'e' l'asta di TSM e gli oggetti sono piu' di uno, o TSM non
-- ha preso la ricerca), "nothing" (niente da cercare),
-- "no-auctionator" (senza Auctionator si cerca un oggetto alla volta),
-- "failed" (Auctionator ha rifiutato).
function ShoppingList:SearchAtAuction(materials, onDone)
    onDone = onDone or function() end
    if not self:IsAuctionHouseOpen() then return false, "closed" end
    local wanted = Planner.SearchableMissing(materials, searchable)
    if #wanted == 0 then return false, "nothing" end
    if self:IsTSMAuctionShown() then
        -- Un oggetto solo lo cerca TSM; una lista no, per quella c'e' la stringa.
        if #wanted == 1 and tsmSearch(wanted[1].itemID) then return true end
        return false, "tsm-ui"
    end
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
    -- Il fabbisogno di una riga mia cambia con le borse (SelfParts).
    self._needByItem = nil
    if self._inventoryTimer then return end
    if #self:GetEntries() == 0 and not self:HasWorkingOrders() then return end
    self._inventoryTimer = self:ScheduleTimer(function()
        self._inventoryTimer = nil
        self:SendMessage(CHANGED_MESSAGE, "inventory")
    end, 0.5)
end
