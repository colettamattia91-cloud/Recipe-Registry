local _, _ns = ...
local Addon = _G.RecipeRegistry
local Data = Addon:NewModule("Data", "AceTimer-3.0")
Addon.Data = Data
local Private = Data._private or {}
Data._private = Private

local GetNumGuildMembers = GetNumGuildMembers
local GetGuildRosterInfo = GetGuildRosterInfo
local GetGuildRosterLastOnline = GetGuildRosterLastOnline
local GetItemInfo = Addon.Compat.GetItemInfo
local GetItemInfoInstant = Addon.Compat.GetItemInfoInstant
local GetSpellInfo = Addon.Compat.GetSpellInfo
local time = time
local pairs = pairs
local ipairs = ipairs
local sort = table.sort
local tostring = tostring

local KNOWN_OWNER_OFFLINE_STALE_DAYS = 14
local ADDON_PEER_STALE_DAYS = 30
local SECONDS_PER_DAY = 86400

local DB_DEFAULTS = {
    global = {
        meta = {
            -- resta 3 anche se lo schema corrente e' il 4: AceDB toglie dal
            -- file i valori uguali al default, quindi un file salvato al 3
            -- puo' non averlo scritto, e un default a 4 lo farebbe passare per
            -- migrato. Il 4 lo scrive DataGuildScope, a migrazione fatta.
            schemaVersion = 3,
            lastWeeklyCleanupAt = 0,
            lastTrustedRosterCleanupAt = 0,
            bootstrapCompletedAt = 0,
        },
        updateNotice = {
            latestRemoteVersionSeen = nil,
            latestRemoteVersionPeer = nil,
            lastNoticedVersion = nil,
            lastUpdateNoticeAt = 0,
            lastProtocolNoticeAt = 0,
            lastNoticedPeer = nil,
            lastNoticedWireVersion = nil,
        },
        -- niente members: dallo schema 4 i membri stanno in un cassetto per
        -- gilda, db.global.guilds e db.global.unguilded (DataGuildScope.lua).
        -- Un default qui ricreerebbe a ogni caricamento la tabella dello
        -- schema 3, che la migrazione deve poter togliere.
        addonPeers = {},
        -- itemID -> copper, learned from merchant windows. Account-wide on
        -- purpose: what a vendor charges is a fact about the item, not about
        -- the character, so one alt visiting a trade-goods vendor fixes the
        -- reagent cost for every character on the account.
        vendorPrices = {},
        syncSaturation = {
            -- [blockKey][fingerprint] = { noProgressCount, saturatedUntil }
            blockFingerprints = {},
        },
    },
    profile = {
        selectedProfession = nil,
        sortMode = "alpha",
        searchMode = "recipe",
        defaultSearchMode = "recipe",
        useRecipeCategories = true,
        showTooltipCrafters = true,
        -- Which top-level tabs are shown. Absent or true means shown; the
        -- Recipes tab is not listed because it cannot be switched off.
        tabs = {
            addon = true,
            collection = true,
        },
        -- Gross by default: the "Sells for" figure doubles as the price to
        -- list an auction at, and taxing it silently would make it useless
        -- for that. Turning this on nets the profit line instead.
        subtractAuctionHouseCut = false,
        recipePrefilters = {
            showRemoteBopOutputRecipes = false,
            hideUncataloguedRecipes = true,
        },
        mainFrame = {
            point = "CENTER",
            relativePoint = "CENTER",
            x = 0,
            y = 0,
            width = 1200,
            height = 750,
        },
        minimap = {
            hide = false,
            minimapPos = 220,
        },
        -- La lista della spesa (Orders/ShoppingList.lua). La lista stessa sta
        -- in RecipeRegistryOrdersDB; qui solo come la si vuole vedere.
        shopping = {
            openAtAuction = true,
            tooltipCounts = true,
            -- I materiali ricetta per ricetta; false: un totale per oggetto.
            groupMaterials = true,
            frame = {
                point = "CENTER",
                relativePoint = "CENTER",
                x = 0,
                y = 0,
            },
        },
        -- Gli ordini per posta (Orders/OrderStore.lua, Orders/MailSend.lua). Gli
        -- ordini stanno in RecipeRegistryOrdersDB; qui solo le preferenze.
        -- sendOnOpen: la coda parte da sola appena si apre la cassetta, senza il
        -- clic su Send. Era spenta perche' la coda prendeva anche le righe della
        -- lista: aprendo la cassetta un ordine partiva con i materiali che si
        -- stavano mettendo da parte per altro. Dal 27/12 le righe partono solo
        -- col loro Send, e la coda ha solo cio' che si e' gia' deciso con un
        -- clic (Mail result, Refuse, il resto di un invio fermato a meta'):
        -- accesa (l'utente, 27/12).
        -- takeMaterials: gli allegati delle buste d'ordine si prendono da soli
        -- alla cassetta, come Open All ma solo per quelle.
        -- askPopup: una richiesta fatta con Ask apre una finestrella con Accept e
        -- Decline, e un suono. Senza, resta la riga in chat.
        -- fillTrades: nello scambio con chi ha accettato, i materiali entrano da
        -- soli. Senza, li mette il bottone sotto la finestra.
        orders = {
            sendOnOpen = true,
            openAtMailbox = true,
            takeMaterials = true,
            askPopup = true,
            fillTrades = true,
            frame = {
                point = "CENTER",
                relativePoint = "CENTER",
                x = 0,
                y = 0,
            },
        },
        -- User-tunable sync knobs. Defaults mirror the internal constants in
        -- Sync.lua and are clamped at read time by Sync:GetBlockPullDelay /
        -- :GetMaxInboundSeedSessions / :GetBlockPullResponseTimeout so a bad
        -- SavedVariables value (or a stale config from an old version) can't
        -- push the sync engine outside safe bounds.
        tuning = {
            blockPullDelaySeconds = 1.0,
            maxInboundSeedSessions = 4,
            blockPullResponseTimeoutSeconds = 60,
        },
    },
}

-- Cosa entra in questa lista, e cosa no.
--
-- Il criterio non e' "il client lo tratta come un mestiere": e' "un compagno di
-- gilda potrebbe chiedertelo". Questo addon e' un elenco di chi sa fare cosa
-- PER GLI ALTRI, e una cosa che fai solo per te non ci appartiene, per quanto
-- somigli a un mestiere nei dati.
--
-- Il caso che lo chiarisce: i veleni del Ladro. Nei dati di Forever hanno 26
-- ricette, una progressione, categorie e una skill line tutta loro (la 40), e
-- da fuori sono indistinguibili da un mestiere. Ma un Ladro i veleni se li fa
-- per giocare, non li vende e non ha un trainer che insegni ricette nascoste:
-- nessuno gli scrivera' mai per averne uno. Stessa storia dell'addestramento
-- del pet del Cacciatore, che su TBC passava dal frame dei mestieri senza per
-- questo essere un mestiere.
--
-- Se un giorno una di queste finisce comunque nel dataset -- basta che qualcuno
-- apra quella finestra mentre il Collector gira -- non fa danno: l'addon guarda
-- questa lista, e cio' che non c'e' lo ignora.
local TRACKED = {
    ["Alchemy"] = true,
    ["Blacksmithing"] = true,
    ["Cooking"] = true,
    ["Enchanting"] = true,
    ["Engineering"] = true,
    -- Le professioni di raccolta hanno ricette proprie su Forever -- il sistema
    -- di campeggio ne da' a tutte e tre -- mentre su TBC non ne hanno nessuna,
    -- ed e' il motivo per cui nell'albero TBC Fishing manca del tutto e
    -- Herbalism e Skinning sono tracciate ma senza una scheda nella UI.
    ["Fishing"] = true,
    -- First Aid non e' tracciata nell'albero TBC. Su Forever si': il client la
    -- restituisce da GetProfessions come gli altri mestieri, e qui ha ricette
    -- che vale la pena dichiarare alla gilda.
    ["First Aid"] = true,
    ["Herbalism"] = true,
    ["Leatherworking"] = true,
    ["Mining"] = true,
    ["Skinning"] = true,
    ["Tailoring"] = true,
}

local PROFESSION_SPELL_IDS = {
    ["Alchemy"] = 2259,
    ["Blacksmithing"] = 2018,
    ["Cooking"] = 2550,
    ["Enchanting"] = 7411,
    ["Engineering"] = 4036,
    ["First Aid"] = 3273,
    -- l'unico ID di questa tabella non verificato su questo client: serve solo
    -- a costruire la mappa dei nomi localizzati, quindi se fosse sbagliato il
    -- mestiere resterebbe riconoscibile in inglese e muto nelle altre lingue
    ["Fishing"] = 7620,
    ["Herbalism"] = 2366,
    ["Leatherworking"] = 2108,
    ["Mining"] = 2575,
    ["Skinning"] = 8613,
    ["Tailoring"] = 3908,
}

local TITLE_ALIAS_SPELL_IDS = {
    ["Mining"] = 2656,
}

-- Le specializzazioni che questo client conosce.
--
-- Ogni voce lega un nome da mostrare allo spell ID che il personaggio deve
-- sapere perche' quella specializzazione sia sua; detectSpecialization li
-- interroga con IsSpellKnown.
--
-- Niente Alchemy e niente Tailoring. L'albero TBC ne elenca sei -- le maestrie
-- Potion/Elixir/Transmutation e le vie Mooncloth/Shadoweave/Spellfire -- e sono
-- roba di TBC: interrogando GetSpellInfo su tutti e sedici gli ID il
-- 2026-09-18, quei sei sono gli unici a rispondere nil, mentre i dieci vanilla
-- rispondono tutti. Tenerli non faceva danno, perche' IsSpellKnown su uno spell
-- inesistente dice false e nessuno vedeva niente, ma erano peso morto che
-- raccontava una cosa falsa su questo gioco.
--
-- Quello che manca, e che da qui non si puo' sapere: le specializzazioni che
-- Forever abbia aggiunto di suo. Un ID che non conosciamo non si scopre
-- interrogando il client, si scopre dal datamining -- stesso buco del dataset
-- delle ricette, e si chiude dalla stessa parte.
local PROFESSION_SPECIALIZATIONS = {
    ["Blacksmithing"] = {
        { name = "Armorsmith",            spellID = 9788  },
        { name = "Master Axesmith",       spellID = 17041 },
        { name = "Master Hammersmith",    spellID = 17040 },
        { name = "Master Swordsmith",     spellID = 17039 },
        { name = "Weaponsmith",           spellID = 9787  },
    },
    ["Leatherworking"] = {
        { name = "Dragonscale Leatherworking", spellID = 10656 },
        { name = "Elemental Leatherworking",   spellID = 10658 },
        { name = "Tribal Leatherworking",      spellID = 10660 },
    },
    ["Engineering"] = {
        { name = "Gnomish Engineering",   spellID = 20219 },
        { name = "Goblin Engineering",    spellID = 20222 },
    },
}

local localeMap
local recipeValidityCache = {}

local function cloneArray(src)
    if type(src) ~= "table" then return src end
    local out = {}
    for i = 1, #src do
        out[i] = src[i]
    end
    return out
end

local function countRecipeKeys(recipeKeys)
    local count = 0
    for _ in pairs(recipeKeys or {}) do
        count = count + 1
    end
    return count
end

local function countKeys(tbl)
    local count = 0
    for _ in pairs(tbl or {}) do
        count = count + 1
    end
    return count
end

local function cloneTableShallow(src)
    local out = {}
    for key, value in pairs(src or {}) do
        out[key] = value
    end
    return out
end

local function nowMs()
    if type(debugprofilestop) == "function" then
        return debugprofilestop()
    end
    if type(GetTime) == "function" then
        return GetTime() * 1000
    end
    return 0
end

Private.countRecipeKeys = countRecipeKeys
Private.countKeys = countKeys
Private.cloneTableShallow = cloneTableShallow
Private.nowMs = nowMs

local function safeGetItemName(itemID)
    if not itemID then return nil end
    local itemName = GetItemInfo(itemID)
    return itemName
end

local function safeGetSpellName(spellID)
    if not spellID then return nil end
    return GetSpellInfo(spellID)
end

local function getItemData(itemID)
    if not itemID then return nil, nil, nil, nil end
    local name, link, quality, _, _, _, _, _, _, icon = GetItemInfo(itemID)
    if not icon and GetItemInfoInstant then
        local _, _, _, _, instantIcon = GetItemInfoInstant(itemID)
        icon = instantIcon
    end
    return name, icon, quality, link
end

local function safeGetItemIcon(itemID)
    local _, icon = getItemData(itemID)
    return icon
end

local function shouldRefreshItemName(name, itemID)
    if not itemID then return false end
    if not name or name == "" then return true end
    return name == ("item:" .. tostring(itemID))
end

local MAX_REASONABLE_RECIPE_KEY = 100000000
-- Pure-shape validity check. Two peers running different addon versions,
-- different metadata builds, or different locales must agree on whether
-- a key passes this gate — otherwise their block contentKeys diverge and
-- the block fingerprints never converge, producing endless re-pull loops
-- where addedRecipes=0 but counts and fingerprints stay mismatched.
-- The earlier metadata + subtext fallback was a semantic check ("does
-- this look like a real craft spell?") and belongs in the UI/cleanup
-- gates, not in the wire-facing validity check shared by all peers.
local function isValidRecipeKey(recipeKey)
    local n = tonumber(recipeKey)
    if not n then return false end
    if recipeValidityCache[n] ~= nil then
        return recipeValidityCache[n]
    end
    if n == 0 or math.abs(n) > MAX_REASONABLE_RECIPE_KEY then
        recipeValidityCache[n] = false
        return false
    end
    recipeValidityCache[n] = true
    return true
end

local function formatReagents(reagentIDs, reagentCounts)
    local parts = {}
    for i = 1, #(reagentIDs or {}) do
        local reagentID = reagentIDs[i]
        local reagentCount = (reagentCounts and reagentCounts[i]) or 1
        local reagentName = safeGetItemName(reagentID) or ("item:" .. tostring(reagentID))
        parts[#parts + 1] = string.format("%s x%d", reagentName, reagentCount)
    end
    return table.concat(parts, ", ")
end

local function detectSpecialization(professionName)
    local specs = PROFESSION_SPECIALIZATIONS[professionName]
    if not specs then return nil end
    for _, spec in ipairs(specs) do
        if IsSpellKnown and IsSpellKnown(spec.spellID) then
            return spec.name
        end
    end
    return nil
end

-- L'ID dell'abilita' di un mestiere. Esiste perche' la UI ne ha bisogno per
-- l'icona della scheda e la tabella sopra e' l'unica copia che ne teniamo: una
-- seconda, in UI/MainFrame.lua, era identica e si sarebbe scordata il giorno
-- che un mestiere entra o esce.
function Data:GetProfessionSpellID(professionName)
    return PROFESSION_SPELL_IDS[professionName]
end

local function buildLocaleMap()
    localeMap = {}
    for canonical, spellID in pairs(PROFESSION_SPELL_IDS) do
        local localized = GetSpellInfo(spellID)
        if localized then localeMap[localized] = canonical end
    end
    for canonical, spellID in pairs(TITLE_ALIAS_SPELL_IDS) do
        local localized = GetSpellInfo(spellID)
        if localized then localeMap[localized] = canonical end
    end
    localeMap["Smelting"] = "Mining"
end

local function lowerSafe(v)
    if v == nil then return "" end
    return tostring(v):lower()
end

local function extractItemID(link)
    if not link then return nil end
    local rawItemID = link:match("item:(%-?%d+)")
    if not rawItemID then
        if link:find("item:", 1, true) then
            return nil, "item-link"
        end
        return nil
    end
    local itemID = tonumber(rawItemID)
    if itemID and itemID > 0 and itemID <= MAX_REASONABLE_RECIPE_KEY then
        return itemID
    end
    return nil, itemID or rawItemID
end

local function extractSpellID(link)
    if not link then return nil end
    local spellID = link:match("enchant:(%d+)") or link:match("spell:(%d+)")
    return spellID and tonumber(spellID) or nil
end

local function newScanTelemetry()
    return {
        signals = 0,
        scansStarted = 0,
        scansChanged = 0,
        scansUnchanged = 0,
        scansSkipped = 0,
        scansFailed = 0,
        scanAutoSuppressedUnchanged = 0,
        scanSkippedWeaponSkill = 0,
        scanSkippedGenericSkill = 0,
        scanTriggeredRecipeLearned = 0,
        scanTriggeredManual = 0,
        suspectedPartial = 0,
        invalidRecipesBlocked = 0,
        invalidRecipesSnapshot = 0,
        invalidRecipesInbound = 0,
        invalidRecipesCleaned = 0,
        lastInvalidRecipeKey = nil,
        lastInvalidRecipeContext = nil,
        lastInvalidRecipeMember = nil,
        lastInvalidRecipeProfession = nil,
        lastProfession = nil,
        lastSkipReason = nil,
        lastScanReason = nil,
        lastScanNotifyMode = nil,
    }
end

Private.TRACKED = TRACKED
Private.cloneArray = cloneArray
Private.safeGetItemName = safeGetItemName
Private.safeGetSpellName = safeGetSpellName
Private.getItemData = getItemData
Private.safeGetItemIcon = safeGetItemIcon
Private.shouldRefreshItemName = shouldRefreshItemName
Private.isValidRecipeKey = isValidRecipeKey
Private.formatReagents = formatReagents
Private.detectSpecialization = detectSpecialization
-- Published on the module so the collection projection can map a
-- stored specialization name back to the spell ID the metadata library
-- reports as a recipe requirement.
Data.PROFESSION_SPECIALIZATIONS = PROFESSION_SPECIALIZATIONS
Private.buildLocaleMap = buildLocaleMap
Private.lowerSafe = lowerSafe
Private.extractItemID = extractItemID
Private.extractSpellID = extractSpellID
Private.newScanTelemetry = newScanTelemetry

function Data:OnInitialize()
    -- Niente di salvato: l'addon e' appena stato installato, e il tutorial di
    -- base si mostra solo a lui (UI/Tutorial.lua). Dopo AceDB non si sa piu'.
    local fresh = type(_G.RecipeRegistryDB) ~= "table"
    Addon.db = LibStub("AceDB-3.0"):New("RecipeRegistryDB", DB_DEFAULTS, true)
    self.db = Addon.db
    if fresh then Addon.db.global.tutorial = { fresh = true, seen = {} } end
    if type(_G.RecipeRegistryCharDB) ~= "table" then
        _G.RecipeRegistryCharDB = {}
    end
    if type(_G.RecipeRegistryCharDB.favorites) ~= "table" then
        _G.RecipeRegistryCharDB.favorites = {}
    end
    -- Il catalogo dei mestieri serviva solo alla scansione al login, che non
    -- c'e' piu': chi l'ha nel file lo perde qui, invece di portarselo dietro.
    _G.RecipeRegistryCharDB.recipeCatalog = nil
    Addon.charDB = _G.RecipeRegistryCharDB
    self._scanNeededByProfession = {}
    self._genericScanAttempts = {}
    self._scanTelemetry = newScanTelemetry()
    -- Deprecated compatibility mirror. New code tracks pending scan work by
    -- profession plus a generic fallback for recipe events that do not identify
    -- the changed profession.
    self._scanNeeded = false
    if type(self.db.profile.minimap) ~= "table" then
        self.db.profile.minimap = {
            hide = false,
            minimapPos = 220,
        }
    else
        if self.db.profile.minimap.hide == nil then self.db.profile.minimap.hide = false end
        if type(self.db.profile.minimap.minimapPos) ~= "number" then
            local legacyAngle = self.db.profile.minimap.angle
            if type(legacyAngle) == "number" then
                if math.abs(legacyAngle) <= (math.pi * 2 + 0.001) then
                    self.db.profile.minimap.minimapPos = math.deg(legacyAngle) % 360
                else
                    self.db.profile.minimap.minimapPos = legacyAngle % 360
                end
            else
                self.db.profile.minimap.minimapPos = 220
            end
        end
    end
    if self.db.profile.searchMode ~= "materials" then
        self.db.profile.searchMode = "recipe"
    end
    if self.db.profile.defaultSearchMode ~= "materials" then
        self.db.profile.defaultSearchMode = "recipe"
    end
    if self.db.profile.useRecipeCategories == nil then
        self.db.profile.useRecipeCategories = true
    end
    -- The collection tab was called "Missing recipes" until 2.3.0, and its
    -- three settings were stored under that name. Carried over rather than
    -- defaulted, because two of them are choices the user made: a profession
    -- they switched off would come back on, and a tab they hid would reappear.
    -- The old key still being present is itself the signal that nothing has
    -- been written under the new name yet, so the carried value wins outright.
    -- Checking the new key for nil instead would lose the tab setting, whose
    -- default AceDB has already filled in by the time this runs.
    local profile = self.db.profile
    if profile.missingRecipesDisabledProfessions ~= nil then
        profile.collectionDisabledProfessions = profile.missingRecipesDisabledProfessions
        profile.missingRecipesDisabledProfessions = nil
    end
    if profile.missingRecipesLearnableOnly ~= nil then
        -- The old switch had two states over a list that never showed a
        -- learned recipe, so its "on" is the new "ready" and its "off" is
        -- "unlearned" -- not "all", which shows a half of the tab the user has
        -- never seen.
        profile.collectionFilter = profile.missingRecipesLearnableOnly == true
            and "ready" or "unlearned"
        profile.missingRecipesLearnableOnly = nil
    end
    if type(profile.tabs) == "table" and profile.tabs.missing ~= nil then
        profile.tabs.collection = profile.tabs.missing
        profile.tabs.missing = nil
    end
    if profile.selectedProfession == "Missing recipes" then
        profile.selectedProfession = "Collection"
    end

    if type(self.db.profile.recipePrefilters) ~= "table" then
        self.db.profile.recipePrefilters = {
            showRemoteBopOutputRecipes = false,
            hideUncataloguedRecipes = true,
        }
    else
        local prefilters = self.db.profile.recipePrefilters
        if prefilters.showRemoteBopOutputRecipes == nil then
            prefilters.showRemoteBopOutputRecipes = false
        end
        if prefilters.hideUncataloguedRecipes == nil then
            prefilters.hideUncataloguedRecipes = true
        end
        -- The "profitable crafts only" filter is gone (2026-12-26): the
        -- profit sort says the same without hiding anything. A saved "on"
        -- would be a setting nothing reads, so it goes with it.
        prefilters.showOnlyProfitableRecipes = nil
    end
    self._onlineCache = {}
    self._guildMetaCache = {}
    self._guildRosterBuiltAt = 0
    self._guildRosterRefreshRequestedAt = 0
    self._rosterPreflightState = {
        pending = false,
        trusted = false,
        reason = "not-requested",
        snapshot = nil,
        snapshotCount = 0,
        knownActive = 0,
        knownOwnersChecked = 0,
        changedOwners = 0,
        evaluatedAt = 0,
        requestedAt = 0,
        requestReason = nil,
        source = nil,
    }
    self._currentProfs = {}
    self:MigrateDatabase()
    if Addon.MarkSavedVariablesReady then
        Addon:MarkSavedVariablesReady("addon-initialize")
    elseif Addon.Sync then
        Addon.Sync._savedVariablesReadyBootstrap = true
        if Addon.Sync.SetSavedVariablesReady then
            Addon.Sync:SetSavedVariablesReady("addon-initialize")
        end
    end
end

-- La chiave di proprietario su Forever e' il nome del personaggio. Basta quello.
--
-- Su un client classic la chiave e' "nome-realm", perche' il realm fa parte
-- dell'identita'. Qui no, per due ragioni che si sommano:
--
-- 1. Forever e' dichiarato senza realm. Il client una stringa la risponde
--    comunque (in beta "Classic Beta PvE 2"), ma sembra seguire l'istanza
--    dinamica su cui si gira: lo stesso personaggio potrebbe presentarsi con
--    realm diversi in momenti diversi, e ogni cambio creerebbe un secondo
--    proprietario per la stessa persona. Contenuto diviso a meta', fingerprint
--    che non convergono, e nessun errore da nessuna parte.
-- 2. Il confine che conta e' la gilda, non il realm, ed e' gia' imposto dal
--    trasporto: il sync va in "GUILD" e in "WHISPER" verso il roster, quindi da
--    fuori non arriva niente. Dentro una gilda i nomi sono unici gia' di loro.
--
-- Il realm non lo leggiamo piu', nemmeno per scartarlo. Verificato in gioco il
-- 26/09: il roster (120 membri) elenca nomi nudi, "Kaedros Davian", nessuno con
-- un trattino; il mittente dei messaggi addon arriva nudo sia in GUILD sia in
-- WHISPER; un sussurro al nome completo arriva. Il suffisso "-Realm" che qui si
-- riconosceva e si toglieva non si presenta mai, e il codice che lo faceva era
-- morto.
--
-- Il nome contiene uno spazio ("Nome Cognome") e potrebbe contenere un
-- trattino: nessuna delle due cose e' un problema, nella chiave non c'e' niente
-- da spacchettare.
local function normalizeGuildRosterMemberKey(fullName)
    if type(fullName) ~= "string" or fullName == "" then
        return nil
    end
    return fullName
end

local function computeOfflineDays(yearsOffline, monthsOffline, daysOffline, hoursOffline)
    if yearsOffline == nil and monthsOffline == nil and daysOffline == nil and hoursOffline == nil then
        return nil
    end
    return (tonumber(yearsOffline) or 0) * 365
        + (tonumber(monthsOffline) or 0) * 30
        + (tonumber(daysOffline) or 0)
        + ((tonumber(hoursOffline) or 0) / 24)
end

local function cloneRosterSnapshot(snapshot)
    local out = {}
    for memberKey, present in pairs(snapshot or {}) do
        if present == true then
            out[memberKey] = true
        end
    end
    return out
end

local function buildLiveGuildRosterSnapshot()
    local snapshot = {}
    local details = {}
    local snapshotCount = 0
    local lastOnlineSupported = type(GetGuildRosterLastOnline) == "function"
    local lastOnlineUnavailable = false
    local total = GetNumGuildMembers and (GetNumGuildMembers() or 0) or 0
    for index = 1, total do
        local fullName, _, _, _, _, _, _, _, online = GetGuildRosterInfo and GetGuildRosterInfo(index)
        local memberKey = normalizeGuildRosterMemberKey(fullName)
        if memberKey and not snapshot[memberKey] then
            snapshot[memberKey] = true
            snapshotCount = snapshotCount + 1
            local offlineDays = nil
            local offlineKnown = false
            if online then
                offlineDays = 0
                offlineKnown = true
            elseif lastOnlineSupported then
                offlineDays = computeOfflineDays(GetGuildRosterLastOnline(index))
                offlineKnown = offlineDays ~= nil
                if not offlineKnown then
                    lastOnlineUnavailable = true
                end
            else
                lastOnlineUnavailable = true
            end
            details[memberKey] = {
                online = online == true,
                offlineDays = offlineDays,
                offlineKnown = offlineKnown,
            }
        end
    end
    return snapshot, details, snapshotCount, {
        lastOnlineSupported = lastOnlineSupported,
        lastOnlineUnavailable = lastOnlineUnavailable,
    }
end

-- opts.shareSnapshot: il roster senza copia, per chi lo legge soltanto (l'indice
-- del sync, a ogni lettura). Chi lo vuole modificare non lo chiede.
function Data:GetRosterPreflightState(opts)
    if type(IsInGuild) == "function" and not IsInGuild() then
        return {
            pending = false,
            trusted = true,
            reason = "not-in-guild",
            snapshot = nil,
            snapshotCount = 0,
            knownActive = 0,
            knownOwnersChecked = 0,
            changedOwners = 0,
            evaluatedAt = time(),
            requestedAt = 0,
            requestReason = nil,
            source = "not-in-guild",
        }
    end

    local state = self._rosterPreflightState or {}
    return {
        pending = state.pending == true,
        trusted = state.trusted == true,
        reason = tostring(state.reason or "not-requested"),
        snapshot = state.snapshot
            and (type(opts) == "table" and opts.shareSnapshot == true and state.snapshot
                or cloneRosterSnapshot(state.snapshot))
            or nil,
        snapshotCount = tonumber(state.snapshotCount or 0) or 0,
        knownActive = tonumber(state.knownActive or 0) or 0,
        knownOwnersChecked = tonumber(state.knownOwnersChecked or 0) or 0,
        changedOwners = tonumber(state.changedOwners or 0) or 0,
        evaluatedAt = tonumber(state.evaluatedAt or 0) or 0,
        requestedAt = tonumber(state.requestedAt or 0) or 0,
        requestReason = state.requestReason,
        source = state.source,
    }
end

-- Fermo: l'ultimo roster letto lo dava offline da piu' di 14 giorni, e adesso
-- non e' in linea. La lettura del roster lo mette da parte (stale); questo lo
-- dice a chi altrimenti lo riattiverebbe, cioe' la fusione di un blocco
-- ricevuto da un compagno e la scelta dei blocchi da chiedere. Senza, ogni
-- reload lo rimetteva da parte e il primo compagno col roster vecchio lo
-- ridava come "mancante": il giro a vuoto del 27/12. In linea non e' fermo,
-- qualunque cosa dicesse il roster: e' tornato.
function Data:IsOwnerAway(ownerKey)
    if type(ownerKey) ~= "string" then
        return false
    end
    local state = self._rosterPreflightState
    local away = type(state) == "table" and state.trusted == true and state.away or nil
    if not (away and away[ownerKey]) then
        return false
    end
    return not (self._onlineCache and self._onlineCache[ownerKey] == true)
end

function Data:IsRosterSnapshotPending()
    local state = self._rosterPreflightState or {}
    return state.pending == true
end

function Data:RequestRosterSnapshot(reason, opts)
    opts = opts or {}
    local requestReason = tostring(reason or "login")
    local state = self._rosterPreflightState or {}
    if state.pending == true and not opts.force then
        return false, "already-pending"
    end

    local now = time()
    self._rosterPreflightState = {
        pending = true,
        trusted = false,
        reason = "pending",
        snapshot = nil,
        snapshotCount = 0,
        knownActive = 0,
        knownOwnersChecked = 0,
        changedOwners = 0,
        evaluatedAt = 0,
        requestedAt = now,
        requestReason = requestReason,
        source = tostring(opts.source or "startup"),
    }

    Addon:Tracef("sync","roster-snapshot-requested reason=%s", requestReason)
    local requested = self:RequestGuildRosterRefresh(requestReason, {
        force = true,
        cooldown = tonumber(opts.cooldown or 0) or 0,
    })
    return requested, requested and "requested" or "request-unavailable"
end

function Data:ProcessPendingRosterSnapshot(reason, opts)
    opts = opts or {}
    local state = self._rosterPreflightState or {}
    if state.pending ~= true and opts.force ~= true then
        return false, "not-pending"
    end

    local knownOwnerKeys = self:GetKnownSyncOwnerKeys()
    local now = time()
    local snapshot, details, snapshotCount, capability = buildLiveGuildRosterSnapshot()
    local usable = snapshotCount > 0 or (#knownOwnerKeys == 0)
    if not usable and opts.allowFallback ~= true then
        return false, "not-usable"
    end

    Addon:Tracef("sync",
        "roster-snapshot-received members=%d knownOwners=%d",
        snapshotCount,
        #knownOwnerKeys
    )

    local affectedBlockKeys = {}
    local changedOwners = {}
    local seenBlocks = {}
    local membershipFallbackUsed = false
    local selfKey = self:GetPlayerKey()

    -- Chi non gioca da piu' di 14 giorni, fra tutti quelli del roster e non
    -- solo fra i proprietari gia' noti: la fusione e la scelta dei blocchi da
    -- chiedere devono saperlo anche per chi non abbiamo ancora (IsOwnerAway).
    local away = {}
    if usable then
        for memberKey, detail in pairs(details) do
            if memberKey ~= selfKey and detail.offlineKnown == true
                and (detail.offlineDays or 0) > KNOWN_OWNER_OFFLINE_STALE_DAYS
            then
                away[memberKey] = true
            end
        end
    end

    for index = 1, #knownOwnerKeys do
        local ownerKey = knownOwnerKeys[index]
        local inGuild = snapshot[ownerKey] == true
        local detail = details[ownerKey] or {}
        local offlineDays = detail.offlineKnown == true and detail.offlineDays or nil
        local keepEligible = ownerKey == selfKey
        local staleReason = nil

        if ownerKey ~= selfKey then
            if usable and inGuild ~= true then
                keepEligible = false
                staleReason = "no-longer-in-guild"
            elseif usable and detail.offlineKnown == true then
                keepEligible = (detail.offlineDays or 0) <= KNOWN_OWNER_OFFLINE_STALE_DAYS
                if not keepEligible then
                    staleReason = "offline-14d"
                end
            else
                membershipFallbackUsed = true
                keepEligible = inGuild == true
                if not keepEligible then
                    staleReason = "no-longer-in-guild"
                end
            end
        end

        Addon:Tracef("sync",
            "roster-known-owner-check owner=%s inGuild=%s offlineDays=%s",
            tostring(ownerKey),
            tostring(inGuild == true or ownerKey == selfKey),
            offlineDays and tostring(math.floor(offlineDays)) or "unknown"
        )

        local changed = false
        if keepEligible then
            changed = self:MarkMemberActive(ownerKey, now, "known-owner-eligibility-change")
        else
            changed = self:MarkMemberStale(ownerKey, now, "known-owner-eligibility-change")
            Addon:Tracef("sync",
                "roster-owner-stale owner=%s reason=%s",
                tostring(ownerKey),
                tostring(staleReason or "unknown")
            )
        end

        if changed then
            changedOwners[#changedOwners + 1] = ownerKey
            for _, blockKey in ipairs(self:GetMemberProfessionBlockKeys(ownerKey)) do
                if not seenBlocks[blockKey] then
                    seenBlocks[blockKey] = true
                    affectedBlockKeys[#affectedBlockKeys + 1] = blockKey
                end
            end
        end
    end

    if membershipFallbackUsed or (usable and capability.lastOnlineSupported ~= true) then
        Addon:Trace("sync", "roster-last-online-unavailable fallback=membership-only")
    end

    local knownActive = 0
    for index = 1, #knownOwnerKeys do
        local entry = self:GetMember(knownOwnerKeys[index])
        if knownOwnerKeys[index] == selfKey or (entry and (entry.guildStatus or "active") == "active") then
            knownActive = knownActive + 1
        end
    end

    self._rosterPreflightState = {
        pending = false,
        trusted = true,
        reason = usable and "trusted" or "fallback-membership-only",
        snapshot = usable and cloneRosterSnapshot(snapshot) or nil,
        away = usable and away or nil,
        snapshotCount = usable and snapshotCount or 0,
        knownActive = knownActive,
        knownOwnersChecked = #knownOwnerKeys,
        changedOwners = #changedOwners,
        evaluatedAt = now,
        requestedAt = state.requestedAt or now,
        requestReason = state.requestReason or tostring(reason or "roster-update"),
        source = tostring(opts.source or (usable and "event" or "watchdog")),
    }

    Addon:Tracef("sync",
        "roster-preflight-ready changedOwners=%d",
        #changedOwners
    )

    return true, "processed", {
        reason = #changedOwners > 0 and "known-owner-eligibility-change" or tostring(reason or "roster-preflight"),
        changedOwners = changedOwners,
        affectedBlockKeys = affectedBlockKeys,
        knownOwnerEligibilityChanged = #changedOwners > 0,
        fullDirty = #changedOwners > 0 and #affectedBlockKeys == 0,
        snapshotCount = usable and snapshotCount or 0,
        knownOwnersChecked = #knownOwnerKeys,
        unknownMembersIgnored = math.max(0, snapshotCount - #knownOwnerKeys),
        membershipFallbackUsed = membershipFallbackUsed,
        usableSnapshot = usable,
    }
end

function Data:GetCanonicalProfession(name)
    if not localeMap then buildLocaleMap() end
    return localeMap[name] or name
end

-- Il nome del personaggio come lo scrive il roster, che e' "Nome Cognome".
--
-- Su Forever UnitNameUnmodified da' nome e cognome separati -- verificato in
-- gioco il 26/09: "Kaedros", "Davian". Il secondo valore non puo' essere un
-- realm: Forever non ne ha, e i nomi sono unici anche fra ruleset diversi.
--
-- Fino al 25/09 la chiave si leggeva dal solo primo valore di UnitFullName,
-- che quel giorno ha smesso di essere "Kaedros Davian" ed e' diventato
-- "Kaedros": un secondo proprietario per la stessa persona, che il roster non
-- conosce, sempre offline.
function Data:GetPlayerKey()
    local name, surname = UnitNameUnmodified("player")
    if type(name) ~= "string" or name == "" then return "Unknown" end
    if type(surname) == "string" and surname ~= "" then
        return name .. " " .. surname
    end
    return name
end

-- La chiave e' gia' il nome. Questa resta il posto unico da cui UI e sussurri
-- ricavano come si chiama un proprietario, cosi' se la forma della chiave
-- cambiera' di nuovo ci sara' una riga sola da cambiare.
function Data:GetMemberKeyName(memberKey)
    return memberKey
end

function Data:MemberKeyFromFullName(fullName)
    return normalizeGuildRosterMemberKey(fullName)
end

-- Il dataset dei metadati ha qualcosa da dire?
--
-- Due cancelli dell'addon cancellano o nascondono le ricette che il dataset non
-- conosce: la pulizia automatica e il filtro hideUncataloguedRecipes della UI.
-- Entrambi presuppongono un dataset che sappia le cose, e su TBC e' cosi'. Qui
-- il dataset e' il segnaposto vuoto, e quei due cancelli hanno cancellato tutto
-- e nascosto il resto -- visto in gioco il 2026-09-18, prima le tre ricette di
-- Alchemy sparite otto secondi dopo il login, poi la lista vuota nell'addon.
--
-- Da qui in poi: un dataset che non conosce nessuna ricetta non ha opinioni, e
-- chi lo interroga se ne accorge da questa funzione invece che dedurlo.
--
-- Vale anche quando il dataset vero arrivera'. Su un client che aggiunge
-- ricette di continuo il dataset e' sempre indietro rispetto al gioco, e non
-- sapere di una ricetta non e' un giudizio su quella ricetta.
-- E di questo mestiere, ne sa qualcosa?
--
-- La domanda grossa non basta appena il dataset esiste ma e' parziale, ed e'
-- lo stato normale di un dataset raccolto in gioco: si riempie un mestiere per
-- volta, aprendo quel mestiere. Con la sola MetadataKnowsAnyRecipe, il primo
-- dump di Alchemy accenderebbe i cancelli anche per Cooking -- e le ricette di
-- Cooking, che il dataset non nomina, verrebbero cancellate dalla pulizia e
-- nascoste dalla UI. Un dataset parziale sarebbe peggio di nessun dataset.
--
-- Quindi l'astensione e' per mestiere: si giudica solo cio' di cui si sa
-- qualcosa. L'insieme si costruisce una volta e si butta se il dataset cambia
-- sotto -- cosa che in gioco non succede, ma negli spec si'.
function Data:MetadataKnowsProfession(professionKey)
    if not professionKey then return false end
    local metadata = Addon and Addon.RecipeMetadata
    if type(metadata) ~= "table" then return false end
    local generated = metadata._generated
    local records = type(generated) == "table" and generated.recipesBySpellId or nil
    if type(records) ~= "table" then return false end
    if self._metadataProfessions == nil or self._metadataProfessionsSource ~= records then
        local seen = {}
        for _, record in pairs(records) do
            if type(record) == "table" and record.profession then
                seen[tostring(record.profession):lower()] = true
            end
        end
        self._metadataProfessions = seen
        self._metadataProfessionsSource = records
    end
    return self._metadataProfessions[tostring(professionKey):lower()] == true
end

function Data:MetadataKnowsAnyRecipe()
    local metadata = Addon and Addon.RecipeMetadata
    if type(metadata) ~= "table" then return false end
    if next(metadata._recordsBySpellId or {}) ~= nil then return true end
    local generated = metadata._generated
    if type(generated) ~= "table" then return false end
    return next(generated.recipeItemToSpellId or {}) ~= nil
        or next(generated.createdItemToSpellIds or {}) ~= nil
end

-- Senza il segmento realm questo e' l'unico controllo di forma rimasto fra un
-- peer e il nostro database -- anche per il sync, che lo usa invece di averne
-- uno suo -- quindi deve fermare quello che faceva male:
--   ":"  spezzerebbe le chiavi di blocco "proprietario::professione"
--   "|"  e' l'escape di WoW, e un nome che lo contiene inietta colori e link
--        dentro le stringhe che la UI compone
--   caratteri di controllo, e spazi ai bordi, che darebbero due chiavi gemelle
--   per lo stesso personaggio
function Data:IsValidMemberKey(memberKey)
    if type(memberKey) ~= "string" or memberKey == "" then return false end
    if memberKey:find("[:|%c]") then return false end
    if memberKey:match("^%s") or memberKey:match("%s$") then return false end
    return true
end

function Data:GetAddonPeersDB()
    if type(self.db.global.addonPeers) ~= "table" then
        self.db.global.addonPeers = {}
    end
    return self.db.global.addonPeers
end

function Data:NormalizeAddonPeerEntry(entry, peerKey)
    if type(entry) ~= "table" or not self:IsValidMemberKey(peerKey) then
        return nil
    end

    local firstSeenAt = tonumber(entry.firstSeenAt or entry.lastSeenAt or 0) or 0
    local lastSeenAt = tonumber(entry.lastSeenAt or firstSeenAt or 0) or 0
    if firstSeenAt <= 0 and lastSeenAt > 0 then
        firstSeenAt = lastSeenAt
    end
    if lastSeenAt <= 0 and firstSeenAt > 0 then
        lastSeenAt = firstSeenAt
    end
    if firstSeenAt > 0 and lastSeenAt > 0 and lastSeenAt < firstSeenAt then
        firstSeenAt = lastSeenAt
    end

    entry.firstSeenAt = firstSeenAt
    entry.lastSeenAt = lastSeenAt
    if entry.version ~= nil and entry.addonVersion == nil then
        entry.addonVersion = entry.version
    end
    entry.version = nil
    entry.addonVersion = entry.addonVersion ~= nil and tostring(entry.addonVersion) or "unknown"
    entry.wireVersion = tonumber(entry.wireVersion or 0) or 0
    entry.buildChannel = entry.buildChannel ~= nil and tostring(entry.buildChannel) or "unknown"
    entry.buildId = entry.buildId ~= nil and tostring(entry.buildId) or nil
    return entry
end

function Data:RecordAddonPeer(peerKey, payload, seenAt)
    if not self:IsValidMemberKey(peerKey) then
        return nil
    end

    local payloadType = type(payload)
    if payload ~= nil and payloadType ~= "table" then
        payload = {
            addonVersion = payload,
        }
        payloadType = "table"
    end
    payload = payloadType == "table" and payload or {}

    local peers = self:GetAddonPeersDB()
    local now = tonumber(seenAt or time()) or time()
    local existing = self:NormalizeAddonPeerEntry(peers[peerKey], peerKey)
    local caps = type(payload.caps) == "table" and payload.caps or nil
    local entry = existing or {
        firstSeenAt = now,
    }

    entry.lastSeenAt = now
    entry.addonVersion = payload.addonVersion or payload.version or entry.addonVersion or "unknown"
    entry.wireVersion = payload.wireVersion or (caps and caps.wireVersion) or entry.wireVersion or 0
    entry.buildChannel = payload.buildChannel or (caps and caps.buildChannel) or entry.buildChannel or "unknown"
    entry.buildId = payload.buildId or (caps and caps.buildId) or entry.buildId
    peers[peerKey] = self:NormalizeAddonPeerEntry(entry, peerKey)

    if Addon.UI and Addon.UI.IsAddonStatusView and Addon.UI:IsAddonStatusView() and Addon.RequestRefresh then
        Addon:RequestRefresh("addon-status")
    end

    return peers[peerKey]
end

function Data:TouchAddonPeer(peerKey, version, seenAt)
    if not self:IsValidMemberKey(peerKey) then
        return nil
    end

    local peers = self:GetAddonPeersDB()
    local entry = self:NormalizeAddonPeerEntry(peers[peerKey], peerKey)
    if not entry then
        return nil
    end

    entry.lastSeenAt = tonumber(seenAt or time()) or time()
    if version ~= nil then
        entry.addonVersion = tostring(version)
    end
    peers[peerKey] = self:NormalizeAddonPeerEntry(entry, peerKey)

    if Addon.UI and Addon.UI.IsAddonStatusView and Addon.UI:IsAddonStatusView() and Addon.RequestRefresh then
        Addon:RequestRefresh("addon-status")
    end

    return peers[peerKey]
end

function Data:GetUpdateNoticeState()
    self.db.global.updateNotice = self.db.global.updateNotice or {}
    if self.db.global.updateNotice.latestRemoteVersionPeer ~= nil
        and type(self.db.global.updateNotice.latestRemoteVersionPeer) ~= "string"
    then
        self.db.global.updateNotice.latestRemoteVersionPeer = nil
    end
    if type(self.db.global.updateNotice.lastUpdateNoticeAt) ~= "number" then
        self.db.global.updateNotice.lastUpdateNoticeAt = 0
    end
    if type(self.db.global.updateNotice.lastProtocolNoticeAt) ~= "number" then
        self.db.global.updateNotice.lastProtocolNoticeAt = 0
    end
    if self.db.global.updateNotice.lastSeenVersion ~= nil and self.db.global.updateNotice.latestRemoteVersionSeen == nil then
        self.db.global.updateNotice.latestRemoteVersionSeen = self.db.global.updateNotice.lastSeenVersion
    end
    if self.db.global.updateNotice.lastNoticeAt ~= nil and self.db.global.updateNotice.lastUpdateNoticeAt == 0 then
        self.db.global.updateNotice.lastUpdateNoticeAt = tonumber(self.db.global.updateNotice.lastNoticeAt) or 0
    end
    if self.db.global.updateNotice.lastProtocolWarningAt ~= nil and self.db.global.updateNotice.lastProtocolNoticeAt == 0 then
        self.db.global.updateNotice.lastProtocolNoticeAt = tonumber(self.db.global.updateNotice.lastProtocolWarningAt) or 0
    end
    if self.db.global.updateNotice.lastSeenVersion ~= nil then
        self.db.global.updateNotice.lastSeenVersion = nil
    end
    if self.db.global.updateNotice.lastNoticeAt ~= nil then
        self.db.global.updateNotice.lastNoticeAt = nil
    end
    if self.db.global.updateNotice.lastProtocolWarningAt ~= nil then
        self.db.global.updateNotice.lastProtocolWarningAt = nil
    end
    return self.db.global.updateNotice
end

function Data:GetGlobalMeta()
    self.db.global.meta = self.db.global.meta or {}
    if type(self.db.global.meta.schemaVersion) ~= "number" then
        self.db.global.meta.schemaVersion = 1
    end
    if type(self.db.global.meta.lastWeeklyCleanupAt) ~= "number" then
        self.db.global.meta.lastWeeklyCleanupAt = 0
    end
    if type(self.db.global.meta.lastTrustedRosterCleanupAt) ~= "number" then
        self.db.global.meta.lastTrustedRosterCleanupAt = 0
    end
    if type(self.db.global.meta.bootstrapCompletedAt) ~= "number" then
        self.db.global.meta.bootstrapCompletedAt = 0
    end
    return self.db.global.meta
end

function Data:SetLastWeeklyCleanupAt(ts)
    self:GetGlobalMeta().lastWeeklyCleanupAt = ts or time()
end

function Data:GetMember(memberKey)
    return self:GetMembersDB()[memberKey]
end

function Data:GetMemberSourceType(memberKey)
    if memberKey == self:GetPlayerKey() then
        return "owner"
    end
    return "replica"
end

function Data:GetOrCreateMember(memberKey)
    local db = self:GetMembersDB()
    if not db[memberKey] then
        db[memberKey] = {
            owner = memberKey,
            updatedAt = 0,
            sourceType = self:GetMemberSourceType(memberKey),
            guildStatus = "active",
            lastSeenInGuildAt = time(),
            professions = {},
        }
    end
    self:NormalizeMemberEntry(db[memberKey], memberKey)
    return db[memberKey]
end

function Data:NormalizeProfessionBlock(entry, professionKey, prof)
    prof = prof or {}
    prof.recipes = prof.recipes or {}
    prof.count = countRecipeKeys(prof.recipes)
    -- Legacy `signature` field is no longer used (scan now does set-diff
    -- inline). Strip it on normalize so SavedVariables shed it next save.
    prof.signature = nil
    prof.skillRank = prof.skillRank or 0
    prof.skillMaxRank = prof.skillMaxRank or 0
    prof.specialization = prof.specialization or nil
    prof.lastUpdatedAt = type(prof.lastUpdatedAt) == "number" and prof.lastUpdatedAt or (entry.updatedAt or 0)
    prof.sourceType = prof.sourceType or entry.sourceType or self:GetMemberSourceType(entry.owner)
    prof.guildStatus = prof.guildStatus or entry.guildStatus or "active"
    prof.lastSeenInGuildAt = type(prof.lastSeenInGuildAt) == "number" and prof.lastSeenInGuildAt or (entry.lastSeenInGuildAt or entry.updatedAt or 0)
    return prof
end

function Data:NormalizeMemberEntry(entry, memberKey)
    if type(entry) ~= "table" then return nil end
    entry.owner = entry.owner or memberKey
    entry.updatedAt = entry.updatedAt or 0
    entry.sourceType = entry.sourceType or self:GetMemberSourceType(memberKey)
    entry.guildStatus = entry.guildStatus or "active"
    entry.lastSeenInGuildAt = type(entry.lastSeenInGuildAt) == "number" and entry.lastSeenInGuildAt or (entry.updatedAt or 0)
    entry.staleAt = type(entry.staleAt) == "number" and entry.staleAt or 0
    entry.professions = entry.professions or {}
    for professionKey, prof in pairs(entry.professions) do
        entry.professions[professionKey] = self:NormalizeProfessionBlock(entry, professionKey, prof)
    end
    return entry
end

function Data:MigrateDatabase()
    local meta = self:GetGlobalMeta()
    local schemaVersion = meta.schemaVersion or 1
    local now = time()

    local addonPeers = self:GetAddonPeersDB()
    for peerKey, entry in pairs(addonPeers) do
        if self:IsValidMemberKey(peerKey) then
            addonPeers[peerKey] = self:NormalizeAddonPeerEntry(entry, peerKey)
        else
            addonPeers[peerKey] = nil
        end
    end

    -- Al caricamento la gilda non si sa ancora, quindi niente GetMembersDB: si
    -- normalizzano tutte le tabelle del file. Lo schema 2 riguarda solo quella
    -- dello schema 3, l'unica che puo' venire da un file cosi' vecchio.
    self:ForEachStoredMembersTable(function(members)
        for memberKey, entry in pairs(members) do
            self:NormalizeMemberEntry(entry, memberKey)
        end
    end)

    local legacyMembers = type(self.db.global.members) == "table" and self.db.global.members or {}
    for _, entry in pairs(legacyMembers) do
        if schemaVersion < 2 then
            if entry.owner == self:GetPlayerKey() then
                entry.sourceType = "owner"
            elseif entry.sourceType ~= "bootstrap" then
                entry.sourceType = "replica"
            end
            if not entry.lastSeenInGuildAt or entry.lastSeenInGuildAt <= 0 then
                entry.lastSeenInGuildAt = entry.updatedAt or now
            end
            entry.guildStatus = entry.guildStatus or "active"
            for professionKey, prof in pairs(entry.professions or {}) do
                prof.lastUpdatedAt = prof.lastUpdatedAt or entry.updatedAt or now
                prof.sourceType = prof.sourceType or entry.sourceType
                prof.guildStatus = prof.guildStatus or entry.guildStatus
                prof.lastSeenInGuildAt = prof.lastSeenInGuildAt or entry.lastSeenInGuildAt or now
                entry.professions[professionKey] = self:NormalizeProfessionBlock(entry, professionKey, prof)
            end
        end
    end

    -- Il 4 lo scrive DataGuildScope, quando la tabella dello schema 3 trova la
    -- sua gilda: fino ad allora il file e' ancora un 3.
    meta.schemaVersion = math.max(schemaVersion, 3)
end

function Data:GetMemberProfessionBlockKeys(memberKey)
    local entry = self:GetMember(memberKey)
    local blockKeys = {}
    for professionKey in pairs(entry and entry.professions or {}) do
        local blockKey = self:BuildSyncBlockKey(memberKey, professionKey)
        if blockKey then
            blockKeys[#blockKeys + 1] = blockKey
        end
    end
    sort(blockKeys)
    return blockKeys
end

function Data:MarkOwnerSyncBlocksDirty(memberKey, reason)
    local blockKeys = self:GetMemberProfessionBlockKeys(memberKey)
    if #blockKeys == 0 then
        return false, {}
    end
    for index = 1, #blockKeys do
        self:MarkSyncIndexDirty(reason or "owner-dirty", blockKeys[index])
    end
    return true, blockKeys
end

function Data:GetKnownSyncOwnerKeys()
    local keys = {}
    local selfKey = self:GetPlayerKey()
    local seen = {}
    for memberKey, entry in pairs(self:GetMembersDB()) do
        if not self:IsMockMember(memberKey, entry) and not seen[memberKey] then
            seen[memberKey] = true
            keys[#keys + 1] = memberKey
        end
    end
    if not seen[selfKey] then
        keys[#keys + 1] = selfKey
    end
    sort(keys)
    return keys
end

function Data:InvalidateRecipeCaches(scope)
    -- Two generation tokens for async builders:
    --   * _recipeListCacheGeneration is bumped on invalidations that change
    --     WHICH recipes the list contains (metadata, list, full). The
    --     chunked list builder reads it at start and at commit; mismatch
    --     means the partial rows it just assembled are based on a stale
    --     filter / projection and must not be cached. Presence flips do
    --     NOT bump this — see below.
    --   * _recipeIndexGeneration is bumped only when the index itself is
    --     dropped (metadata or full scope). Presence/list invalidations
    --     leave the content index intact, so an in-flight index build
    --     would needlessly discard its result if it shared the same
    --     token — and presence flips fire often enough during startup
    --     that this would keep the first build from ever finishing.
    if scope == "presence" then
        -- Presence flips (roster online/offline) only affect the sort key
        -- onlineCount, not the set of visible recipes. Clearing the cached
        -- list forces the next refresh to rebuild with fresh online counts;
        -- but bumping the generation here ALSO abandoned every in-flight
        -- list build, and during warmup presence flips arrive faster than
        -- a build can finish — meaning the cache was repeatedly emptied
        -- without ever being repopulated, so each profession switch paid
        -- the full rebuild cost. Letting active builds complete writes a
        -- slightly-stale-by-sort-order result to cache; the next presence
        -- flip will trigger a quick re-sort on the next refresh.
        self._recipeListCache = nil
        self._recipeListCacheOrder = nil
        if Addon.Tooltip and Addon.Tooltip.InvalidateIndex then
            Addon.Tooltip:InvalidateIndex("presence")
        end
        return
    end
    -- Prices change what a detail SHOWS, and -- only while the profitable-only
    -- filter is on -- which recipes the list contains, or, sorted by profit,
    -- in which order. They change neither who
    -- knows what nor how a recipe is catalogued, so the ownership index and the
    -- by-profession map survive: rebuilding those walks every member of the
    -- guild, and an auction scan sends an update every few hundred
    -- milliseconds. The detail cache does have to go, because the cost block
    -- is written into the cached record itself.
    if scope == "prices" then
        self._recipeDetailCache = nil
        self._recipeDetailCacheOrder = nil
        self._recipeDetailCacheReady = nil
        if self.db and self.db.global then
            self.db.global.recipeDetailCache = nil
            self.db.global.recipeDetailCacheOrder = nil
        end
        local profile = Addon.db and Addon.db.profile
        if profile and profile.sortMode == "profit" then
            self._recipeListCacheGeneration = (self._recipeListCacheGeneration or 0) + 1
            self._recipeListCache = nil
            self._recipeListCacheOrder = nil
        end
        return
    end
    self._recipeListCacheGeneration = (self._recipeListCacheGeneration or 0) + 1
    if scope == "members" then
        -- Cambio di cassetto di gilda: chi sa fare cosa e' un altro elenco,
        -- quindi via l'indice e tutto cio' che ne deriva. Non la cache dei
        -- dettagli: descrive le ricette, non chi le conosce, e sta su disco
        -- per risparmiare a ogni login la raffica di GetItemInfo.
        if self.InvalidateRecipeOwnershipIndex then
            self:InvalidateRecipeOwnershipIndex(scope)
        end
        self._recipeListCache = nil
        self._recipeListCacheOrder = nil
        self._recipeIndexGeneration = (self._recipeIndexGeneration or 0) + 1
        self._recipeIndex = nil
        self._recipesByProfession = nil
        if Addon.Tooltip and Addon.Tooltip.InvalidateIndex then
            Addon.Tooltip:InvalidateIndex(scope)
        end
        return
    end
    if scope == "list" then
        -- Content changed (new recipes / new owner / status flip): the
        -- ownership index "who knows recipe X" depends on those facts,
        -- so it must drop here, not under "metadata" which is also fired
        -- for skill-rank-only refreshes that don't change ownership.
        if self.InvalidateRecipeOwnershipIndex then
            self:InvalidateRecipeOwnershipIndex(scope)
        end
        self._recipeListCache = nil
        self._recipeListCacheOrder = nil
        return
    end
    if scope == "metadata" then
        -- "metadata" is fired after every block merge, INCLUDING rank/spec
        -- only refreshes that don't add or remove recipes. The ownership
        -- index is unaffected by rank changes, so dropping it here forces
        -- a full member-walk rebuild on the very next predicate call —
        -- which during sync storms turned into the dominant cost in
        -- RecipePasses (one rebuild per recipe-list refresh after each
        -- merge). DataSnapshot also fires "list" scope when content
        -- actually changed; that path drops ownership above.
        self:_DropRecipeIndexAndDetailCache("metadata")
        return
    end
    if self.InvalidateRecipeOwnershipIndex then
        self:InvalidateRecipeOwnershipIndex(scope or "full")
    end
    self._recipeListCache = nil
    self._recipeListCacheOrder = nil
    self:_DropRecipeIndexAndDetailCache(scope or "full")
end

-- Shared invalidation tail used by both the "metadata" scope and the
-- default/full path. Bumps the index generation, drops the in-memory
-- detail cache and its persistent twin, clears the recipe index and the
-- by-profession map, and notifies the tooltip.
function Data:_DropRecipeIndexAndDetailCache(reason)
    self._recipeIndexGeneration = (self._recipeIndexGeneration or 0) + 1
    self._recipeDetailCache = nil
    self._recipeDetailCacheOrder = nil
    self._recipeDetailCacheReady = nil
    if self.db and self.db.global then
        self.db.global.recipeDetailCache = nil
        self.db.global.recipeDetailCacheOrder = nil
    end
    self._recipeIndex = nil
    self._recipesByProfession = nil
    if Addon.Tooltip and Addon.Tooltip.InvalidateIndex then
        Addon.Tooltip:InvalidateIndex(reason)
    end
end

function Data:IsMemberVisible(memberKey, includeStale)
    local entry = type(memberKey) == "table" and memberKey or self:GetMember(memberKey)
    if not entry then return false end
    if includeStale then return true end
    return (entry.guildStatus or "active") == "active"
end

function Data:IsUserVisibleMember(memberKey, entry, includeStale)
    entry = type(memberKey) == "table" and memberKey or entry or self:GetMember(memberKey)
    if not entry then return false end
    if self:IsMockMember(memberKey, entry) then return false end
    return self:IsMemberVisible(entry, includeStale)
end

function Data:GetSortedMemberKeys(includeStale)
    local keys = {}
    for memberKey, entry in pairs(self:GetMembersDB()) do
        if self:IsUserVisibleMember(memberKey, entry, includeStale) then
            keys[#keys + 1] = memberKey
        end
    end
    sort(keys)
    return keys
end

function Data:GetUiStatusSnapshot(includeStale)
    local members = 0
    local updatedAt = 0
    for memberKey, entry in pairs(self:GetMembersDB()) do
        if self:IsUserVisibleMember(memberKey, entry, includeStale) then
            members = members + 1
            local entryUpdatedAt = tonumber(entry.updatedAt or 0) or 0
            if entryUpdatedAt > updatedAt then
                updatedAt = entryUpdatedAt
            end
            for _, prof in pairs(entry.professions or {}) do
                local profUpdatedAt = tonumber(prof.lastUpdatedAt or prof.lastScan or 0) or 0
                if profUpdatedAt > updatedAt then
                    updatedAt = profUpdatedAt
                end
            end
        end
    end
    return {
        members = members,
        updatedAt = updatedAt,
    }
end

local ADDON_STATUS_LABELS = {
    online_with_addon = "Online with addon",
    online_addon_not_seen = "Online, addon not seen",
    seen_before = "Seen before",
    not_seen_recently = "Not seen recently",
    never_seen = "Never seen",
}

local ADDON_STATUS_ORDER = {
    online_with_addon = 1,
    online_addon_not_seen = 2,
    seen_before = 3,
    not_seen_recently = 4,
    never_seen = 5,
}

local function includesSearchText(haystack, needle)
    if needle == "" then
        return true
    end
    return haystack:find(needle, 1, true) ~= nil
end

local function formatAddonStatusAge(ts)
    ts = tonumber(ts or 0) or 0
    if ts <= 0 then
        return "never"
    end
    local delta = math.max(0, time() - ts)
    if delta < 120 then return "just now" end
    if delta < 3600 then return tostring(math.floor(delta / 60)) .. "m ago" end
    if delta < SECONDS_PER_DAY then return tostring(math.floor(delta / 3600)) .. "h ago" end
    return tostring(math.floor(delta / SECONDS_PER_DAY)) .. "d ago"
end

function Data:GetGuildAddonStatusRows(opts)
    opts = opts or {}
    if (self._guildRosterBuiltAt or 0) <= 0 and GetNumGuildMembers and (GetNumGuildMembers() or 0) > 0 then
        self:RebuildOnlineCache()
    end

    local rosterTotal = countKeys(self._guildMetaCache or {})
    local inGuild = type(IsInGuild) ~= "function" or IsInGuild() == true
    local rosterReady = inGuild and (self._guildRosterBuiltAt or 0) > 0 and rosterTotal > 0
    local requestedRefresh = false

    if not rosterReady then
        if inGuild and self.RequestGuildRosterRefresh then
            requestedRefresh = self:RequestGuildRosterRefresh("addon-status", {
                cooldown = tonumber(opts.refreshCooldown or 10) or 10,
            }) == true
        end
        return {}, {
            rosterReady = false,
            reason = inGuild and "roster-loading" or "not-in-guild",
            requestedRefresh = requestedRefresh,
            rosterTotal = rosterTotal,
            shownRows = 0,
            addonPeersActive = 0,
            lastRosterRefreshAt = self._guildRosterBuiltAt or 0,
            staleAfterDays = tonumber(opts.staleAfterDays or ADDON_PEER_STALE_DAYS) or ADDON_PEER_STALE_DAYS,
            statusCounts = {},
        }
    end

    local staleAfterDays = tonumber(opts.staleAfterDays or ADDON_PEER_STALE_DAYS) or ADDON_PEER_STALE_DAYS
    if staleAfterDays <= 0 then
        staleAfterDays = ADDON_PEER_STALE_DAYS
    end
    local staleAfterSeconds = staleAfterDays * SECONDS_PER_DAY
    local query = lowerSafe(opts.searchText or "")
    local now = time()
    local peers = self:GetAddonPeersDB()
    local selfKey = self:GetPlayerKey()
    local rows = {}
    local statusCounts = {
        online_with_addon = 0,
        online_addon_not_seen = 0,
        seen_before = 0,
        not_seen_recently = 0,
        never_seen = 0,
    }
    local addonPeersActive = 0

    for memberKey, meta in pairs(self._guildMetaCache or {}) do
        local peer = self:NormalizeAddonPeerEntry(peers[memberKey], memberKey)
        local isSelf = memberKey == selfKey
        local lastSeenAt = peer and tonumber(peer.lastSeenAt or 0) or 0
        local firstSeenAt = peer and tonumber(peer.firstSeenAt or 0) or 0
        local hasPeer = lastSeenAt > 0
        local stale = hasPeer and (now - lastSeenAt) > staleAfterSeconds
        local online = meta and meta.online == true or false
        local statusKey

        if isSelf then
            hasPeer = true
            stale = false
            statusKey = "online_with_addon"
            firstSeenAt = firstSeenAt > 0 and firstSeenAt or now
            lastSeenAt = now
        elseif stale then
            statusKey = "not_seen_recently"
        elseif online and hasPeer then
            statusKey = "online_with_addon"
        elseif online then
            statusKey = "online_addon_not_seen"
        elseif hasPeer then
            statusKey = "seen_before"
        else
            statusKey = "never_seen"
        end

        statusCounts[statusKey] = (statusCounts[statusKey] or 0) + 1
        if statusKey == "online_with_addon" then
            addonPeersActive = addonPeersActive + 1
        end

        local statusLabel = ADDON_STATUS_LABELS[statusKey] or statusKey
        local addonVersion = peer and peer.addonVersion or nil
        local wireVersion = peer and peer.wireVersion or nil
        local buildChannel = peer and peer.buildChannel or nil
        local buildId = peer and peer.buildId or nil
        if isSelf then
            addonVersion = Addon.ADDON_VERSION or Addon.DISPLAY_VERSION or addonVersion or "local"
            wireVersion = Addon.WIRE_VERSION or wireVersion or 0
            buildChannel = Addon.BUILD_CHANNEL or buildChannel or "release"
            buildId = Addon.BUILD_ID or buildId
        end

        local row = {
            rowType = "addonStatus",
            memberKey = memberKey,
            label = memberKey,
            name = meta and meta.name or memberKey,
            rankName = meta and meta.rankName or nil,
            rankIndex = meta and meta.rankIndex or nil,
            level = meta and meta.level or nil,
            className = meta and meta.className or nil,
            classFile = meta and meta.classFile or nil,
            zone = meta and meta.zone or nil,
            online = online,
            status = meta and meta.status or nil,
            addonStatusKey = statusKey,
            addonStatusLabel = statusLabel,
            addonStatusOrder = ADDON_STATUS_ORDER[statusKey] or 99,
            addonVersion = addonVersion,
            wireVersion = wireVersion,
            buildChannel = buildChannel,
            buildId = buildId,
            firstSeenAt = firstSeenAt,
            lastSeenAt = lastSeenAt,
            lastSeenAgeText = formatAddonStatusAge(lastSeenAt),
            staleAfterDays = staleAfterDays,
            isLocalPlayer = isSelf,
        }
        row.searchText = table.concat({
            lowerSafe(row.memberKey),
            lowerSafe(row.name),
            lowerSafe(row.rankName),
            lowerSafe(row.addonStatusLabel),
        }, " ")

        if includesSearchText(row.searchText, query) then
            rows[#rows + 1] = row
        end
    end

    sort(rows, function(a, b)
        if (a.addonStatusOrder or 99) ~= (b.addonStatusOrder or 99) then
            return (a.addonStatusOrder or 99) < (b.addonStatusOrder or 99)
        end
        if (a.online and true or false) ~= (b.online and true or false) then
            return a.online == true
        end
        return tostring(a.memberKey or "") < tostring(b.memberKey or "")
    end)

    return rows, {
        rosterReady = true,
        reason = "ready",
        requestedRefresh = requestedRefresh,
        rosterTotal = rosterTotal,
        shownRows = #rows,
        addonPeersActive = addonPeersActive,
        lastRosterRefreshAt = self._guildRosterBuiltAt or 0,
        staleAfterDays = staleAfterDays,
        statusCounts = statusCounts,
    }
end

function Data:DumpAddonAdoptionStatus(opts)
    local rows, summary = self:GetGuildAddonStatusRows(opts or {
        staleAfterDays = ADDON_PEER_STALE_DAYS,
    })
    if not summary or summary.rosterReady ~= true then
        Addon:Print(string.format(
            "Addon status: waiting for guild roster refresh (%s).",
            tostring(summary and summary.reason or "unknown")
        ))
        return
    end

    local counts = summary.statusCounts or {}
    Addon:Print(string.format(
        "Addon status: roster=%d shown=%d addonActive=%d staleAfter=%dd rosterRefresh=%s.",
        summary.rosterTotal or 0,
        summary.shownRows or #rows,
        summary.addonPeersActive or 0,
        summary.staleAfterDays or ADDON_PEER_STALE_DAYS,
        formatAddonStatusAge(summary.lastRosterRefreshAt)
    ))
    Addon:Print(string.format(
        "Addon status counts: onlineWithAddon=%d onlineAddonNotSeen=%d seenBefore=%d notSeenRecently=%d neverSeen=%d.",
        counts.online_with_addon or 0,
        counts.online_addon_not_seen or 0,
        counts.seen_before or 0,
        counts.not_seen_recently or 0,
        counts.never_seen or 0
    ))
end

function Data:MarkMemberActive(memberKey, seenAt, dirtyReason)
    local entry = self:GetMember(memberKey)
    if not entry then return false end
    local changed = (entry.guildStatus or "active") ~= "active" or (entry.staleAt or 0) > 0
    entry.guildStatus = "active"
    entry.lastSeenInGuildAt = seenAt or time()
    entry.staleAt = 0
    for professionKey, prof in pairs(entry.professions or {}) do
        if (prof.guildStatus or "active") ~= "active" then
            changed = true
        end
        prof.guildStatus = "active"
        prof.lastSeenInGuildAt = entry.lastSeenInGuildAt
        entry.professions[professionKey] = self:NormalizeProfessionBlock(entry, professionKey, prof)
    end
    if not changed then
        return false
    end
    Addon:Tracef("sync",
        "member-marked-active owner=%s reason=%s professions=%d",
        tostring(memberKey),
        tostring(dirtyReason or "member-active"),
        countKeys(entry.professions)
    )
    if self.MarkOwnerSyncBlocksDirty then
        self:MarkOwnerSyncBlocksDirty(memberKey, dirtyReason or "member-active")
    end
    return true
end

function Data:MarkMemberStale(memberKey, staleAt, dirtyReason)
    local entry = self:GetMember(memberKey)
    if not entry or entry.owner == self:GetPlayerKey() then return false end
    if entry.guildStatus == "stale" then return false end
    entry.guildStatus = "stale"
    entry.staleAt = staleAt or time()
    for professionKey, prof in pairs(entry.professions or {}) do
        prof.guildStatus = "stale"
        entry.professions[professionKey] = self:NormalizeProfessionBlock(entry, professionKey, prof)
    end
    Addon:Tracef("sync",
        "member-marked-stale owner=%s reason=%s professions=%d",
        tostring(memberKey),
        tostring(dirtyReason or "member-stale"),
        countKeys(entry.professions)
    )
    if self.MarkOwnerSyncBlocksDirty then
        self:MarkOwnerSyncBlocksDirty(memberKey, dirtyReason or "member-stale")
    end
    self:InvalidateRecipeCaches("presence")
    return true
end

function Data:DeleteMember(memberKey)
    if not memberKey then return false end
    local blockKeys = self:GetMemberProfessionBlockKeys(memberKey)
    self:GetMembersDB()[memberKey] = nil
    if self.MarkSyncIndexDirty then
        if #blockKeys > 0 then
            for index = 1, #blockKeys do
                self:MarkSyncIndexDirty("member-delete", blockKeys[index])
            end
        else
            self:MarkSyncIndexDirty("member-delete")
        end
    end
    self:InvalidateRecipeCaches("presence")
    if Addon.Tooltip and Addon.Tooltip.InvalidateIndex then
        Addon.Tooltip:InvalidateIndex()
    end
    return true
end

function Data:IsMockMember(memberKey, entry)
    entry = entry or self:GetMember(memberKey)
    if type(memberKey) == "string"
        and (memberKey:find("__RRMockPeer", 1, true) == 1 or memberKey:find("__RRMockOwner", 1, true) == 1) then
        return true
    end
    return entry and entry.isMock == true or false
end

function Data:DeleteMockMembers()
    local removed = 0
    local members = self:GetMembersDB()
    for memberKey, entry in pairs(members) do
        if self:IsMockMember(memberKey, entry) then
            local blockKeys = self:GetMemberProfessionBlockKeys(memberKey)
            members[memberKey] = nil
            removed = removed + 1
            if self.MarkSyncIndexDirty then
                if #blockKeys > 0 then
                    for index = 1, #blockKeys do
                        self:MarkSyncIndexDirty("mock-cleanup", blockKeys[index])
                    end
                else
                    self:MarkSyncIndexDirty("mock-cleanup")
                end
            end
        end
    end
    if removed > 0 then
        self:InvalidateRecipeCaches("presence")
        if Addon.Tooltip and Addon.Tooltip.InvalidateIndex then
            Addon.Tooltip:InvalidateIndex()
        end
    end
    return removed
end

function Data:RebuildOnlineCache()
    local previousOnline = self._onlineCache or {}
    local previousMeta = self._guildMetaCache or {}
    local nextOnline = {}
    local nextMeta = {}
    local delta = {
        presenceChanged = false,
        membershipChanged = false,
        guildStatusChanged = false,
        knownMembersChanged = false,
        onlineCountChanged = false,
        onlineCount = 0,
        previousOnlineCount = countKeys(previousOnline),
    }
    for i = 1, GetNumGuildMembers() do
        local fullName, rankName, rankIndex, level, classDisplayName, zone, publicNote, officerNote, online, status, classFileName = GetGuildRosterInfo(i)
        local memberKey = fullName and normalizeGuildRosterMemberKey(fullName)
        if memberKey then
            if online then
                nextOnline[memberKey] = true
                delta.onlineCount = delta.onlineCount + 1
            end
            nextMeta[memberKey] = {
                name = fullName,
                rankName = rankName,
                rankIndex = rankIndex,
                level = level,
                className = classDisplayName,
                classFile = classFileName,
                zone = zone,
                online = online and true or false,
                status = status,
            }
        end
    end
    for memberKey, meta in pairs(nextMeta) do
        local previous = previousMeta[memberKey]
        if not previous then
            delta.membershipChanged = true
            delta.knownMembersChanged = true
        else
            if (previous.online and true or false) ~= (meta.online and true or false) then
                delta.presenceChanged = true
            end
            if previous.status ~= meta.status then
                delta.guildStatusChanged = true
                delta.knownMembersChanged = true
            end
            if previous.rankIndex ~= meta.rankIndex
                or previous.level ~= meta.level
                or previous.classFile ~= meta.classFile
                or previous.zone ~= meta.zone then
                delta.knownMembersChanged = true
            end
        end
    end
    for memberKey in pairs(previousMeta) do
        if not nextMeta[memberKey] then
            delta.membershipChanged = true
            delta.knownMembersChanged = true
            if previousOnline[memberKey] then
                delta.presenceChanged = true
            end
        end
    end
    if delta.previousOnlineCount ~= delta.onlineCount then
        delta.onlineCountChanged = true
    end
    self._onlineCache = nextOnline
    self._guildMetaCache = nextMeta
    self._guildRosterBuiltAt = time()
    return delta
end

function Data:IsMemberOnline(memberKey)
    return self._onlineCache[memberKey] == true
end

function Data:GetGuildMemberMeta(memberKey)
    return self._guildMetaCache and self._guildMetaCache[memberKey] or nil
end

function Data:RequestGuildRosterRefresh(_reason, opts)
    opts = opts or {}
    local now = time()
    local cooldown = tonumber(opts.cooldown or 0) or 0
    if not opts.force and cooldown > 0 and (now - (self._guildRosterRefreshRequestedAt or 0)) < cooldown then
        return false
    end
    self._guildRosterRefreshRequestedAt = now
    if C_GuildInfo and C_GuildInfo.GuildRoster then
        C_GuildInfo.GuildRoster()
        return true
    end
    if GuildRoster then
        GuildRoster()
        return true
    end
    return false
end
