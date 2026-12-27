-- Solo per noi: le scene degli screenshot degli ordini, per il README e la
-- pagina di CurseForge (l'utente odia farli a mano, 27/12).
--
-- Non sta nel TOC del repo. La installa `deploy-beta.ps1 -Shots`, che la
-- aggiunge in coda al TOC installato; il deploy dopo, senza -Shots, la toglie.
-- Non va in uno zip (il deploy rifiuta -Shots con -Zip) e non va nel rilascio
-- (local-tests non arriva su main).
--
--   /rrshots            tutte le scene che si possono fare qui
--   /rrshots <scena>    una sola; "recipe <testo>" cerca quel testo
--   /rrshots list       l'elenco, con cosa manca per farle
--
-- Ogni scena prepara le finestre, scatta con Screenshot() e scrive in
-- RecipeRegistryLogDB.shots dove stava ogni finestra, in frazioni dello
-- schermo dall'angolo in alto a sinistra: il ritaglio si fa dopo, sul file, a
-- qualunque risoluzione. Il file dello screenshot non lo sappiamo, ma WoW lo
-- chiama con data e ora: si appaia con `at`. WoW scrive le SavedVariables al
-- /reload e al logout, quindi le posizioni arrivano sul disco solo dopo.
--
-- Le scene usano i dati veri: la lista, le liste salvate e gli ordini di chi
-- e' in gioco. Quelle che non hanno niente da mostrare si saltano e lo dicono.

local Addon = _G.RecipeRegistry
if not Addon then return end

local SETTLE = 1.2   -- dalla scena pronta allo scatto: disposizione, icone
local GAP = 3.5      -- dallo scatto alla scena dopo: sparisce "Screen captured"
local WAIT = 5       -- quanto si aspetta l'esito di Screenshot()
local KEEP = 60      -- le posizioni tenute nel registro, dalle piu' recenti

local function say(text)
    print("|cffffd100Recipe Registry shots:|r " .. text)
end

local function shopping() return Addon.ShoppingList end
local function window() return Addon.ShoppingListFrame end
local function craftFrame()
    local w = window()
    return w and w.frame
end

-- Dove sta una finestra, in frazioni dello schermo; nil se non si vede.
local function rectOf(frame)
    if not (frame and frame.IsShown and frame:IsShown()) then return nil end
    local left, right, top, bottom = frame:GetLeft(), frame:GetRight(), frame:GetTop(), frame:GetBottom()
    if not (left and right and top and bottom) then return nil end
    local scale = frame:GetEffectiveScale() / UIParent:GetEffectiveScale()
    local width, height = UIParent:GetWidth(), UIParent:GetHeight()
    local function round(value) return math.floor(value * 10000 + 0.5) / 10000 end
    return {
        x0 = round(left * scale / width), x1 = round(right * scale / width),
        y0 = round(1 - top * scale / height), y1 = round(1 - bottom * scale / height),
    }
end

-- Fra una scena e l'altra: niente menu o finestrelle della scena prima.
local function tidy()
    local w = window()
    local f = craftFrame()
    if w and w.HideCrafterPicker then w:HideCrafterPicker() end
    if f and f.savedPopup then f.savedPopup:Hide() end
    if Addon.Style and Addon.Style.HideMenu then Addon.Style.HideMenu() end
    GameTooltip:Hide()
end

local function hideMain()
    local UI = Addon.UI
    if UI and UI.frame and UI.frame:IsShown() then UI.frame:Hide() end
end

local function showCraftList(tab)
    hideMain()
    window():Show(tab)
    return craftFrame()
end

-- La ricetta della scena recipe: il testo dato, se c'e'; se no la prima della
-- Craft list, o della prima lista salvata quando la Craft list e' vuota (dopo
-- un giro di ordini lo e', 27/12).
local function sceneRecipe(text)
    if text then return { label = text } end
    local SL = shopping()
    if not SL then return nil end
    local entry = SL:GetEntries()[1]
    if not entry then
        local saved = SL:GetSavedLists()[1]
        entry = saved and saved.entries and saved.entries[1]
    end
    local info = entry and SL:ResolveRecipe(entry)
    if not (info and info.label) then return nil end
    return { label = info.label, recipeKey = entry.recipeKey }
end

-- La prima riga della lista che ha qualcuno a cui chiederla.
local function rowWithCrafters()
    local f = craftFrame()
    local SL = shopping()
    for _, row in ipairs(f and f.recipeScroll and f.recipeScroll.rows or {}) do
        local entry = row:IsShown() and row.entry
        if entry and #SL:Crafters(entry.recipeKey) > 0 then return row end
    end
    return nil
end

local SCENES = {
    {
        name = "recipe",
        about = "a recipe with its crafters: Order and + List",
        ready = function()
            if not Addon.UI then return "no main window" end
            if not sceneRecipe() then return "no recipe in the Craft list or in a saved list" end
            return true
        end,
        setup = function(text)
            local pick = sceneRecipe(text)
            if not pick then return nil, nil, "no recipe to show" end
            -- La Craft list starebbe sopra il dettaglio della ricetta.
            local f = craftFrame()
            if f and f:IsShown() then f:Hide() end
            local UI = Addon.UI
            UI:CreateMainFrame()
            if not UI.frame:IsShown() then UI:Toggle() end
            if UI.GetMainView and UI:GetMainView() ~= "recipes" then UI:SetMainView("recipes") end
            -- Tutti i mestieri: con un filtro sul mestiere sbagliato la ricerca
            -- non trova niente. finish() rimette quello di prima.
            UI.selectedProfession = nil
            if UI.frame.searchBox then
                UI.frame.searchBox:SetText(pick.label)
                UI.frame.searchBox:ClearFocus()
            end
            if pick.recipeKey then UI.selectedRecipeKey = pick.recipeKey end
            if UI.RefreshProfessionButtons then UI:RefreshProfessionButtons() end
            if UI.RefreshRecipeList then UI:RefreshRecipeList() end
            if UI.RefreshDetailPanel then UI:RefreshDetailPanel() end
            return { main = UI.frame }, 2.5
        end,
    },
    {
        name = "mylist",
        about = "My list: crafters, materials, bank and alt colours",
        ready = function()
            if #shopping():GetEntries() == 0 then return "the Craft list is empty" end
            return true
        end,
        setup = function()
            return { craft = showCraftList("mine") }
        end,
    },
    {
        name = "picker",
        about = "choosing the crafter, with the search",
        ready = function()
            if #shopping():GetEntries() == 0 then return "the Craft list is empty" end
            return true
        end,
        setup = function()
            local f = showCraftList("mine")
            window():Refresh()
            local row = rowWithCrafters()
            if not row then return nil, nil, "no row in the list has a crafter to choose" end
            window():ShowCrafterMenu(row)
            local picker = window().picker
            if picker and picker.search then picker.search:ClearFocus() end
            return { craft = f, picker = picker }
        end,
    },
    {
        name = "saved",
        about = "Saved lists, with one open",
        ready = function()
            if #shopping():GetSavedLists() == 0 then return "no saved list: save one first" end
            return true
        end,
        setup = function()
            local f = showCraftList("mine")
            local popup = f.savedPopup
            if not popup:IsShown() then window():ToggleSavedLists() end
            popup.nameBox:ClearFocus()
            local first = popup.rows[1]
            if first and first.list and not popup.expanded[first.list.name:lower()] then
                window():ToggleSavedList(first)
            end
            return { craft = f, saved = popup }
        end,
    },
    {
        name = "others",
        about = "For others: the orders you got, Craft next and Deliver",
        ready = function()
            if #Addon.OrderStore:List("in", true) == 0 then return "no open order for this character" end
            return true
        end,
        setup = function()
            return { craft = showCraftList("others") }
        end,
    },
    {
        name = "history",
        about = "History",
        ready = function()
            if #Addon.OrderStore:History() == 0 then return "the history is empty" end
            return true
        end,
        setup = function()
            return { craft = showCraftList("history") }
        end,
    },
    {
        name = "mailbox",
        about = "at the mailbox: the list beside the mail, Send waiting",
        ready = function()
            if not (MailFrame and MailFrame:IsShown()) then return "open a mailbox first" end
            return true
        end,
        setup = function()
            hideMain()
            window():ShowForMailbox("mine")
            return { mail = MailFrame, craft = craftFrame() }
        end,
    },
}

local function findScene(name)
    for _, scene in ipairs(SCENES) do
        if scene.name == name then return scene end
    end
    return nil
end

local function shotsLog()
    local db = _G.RecipeRegistryLogDB
    if type(db) ~= "table" then return nil end
    if type(db.shots) ~= "table" then db.shots = {} end
    return db.shots
end

local function record(entry)
    local log = shotsLog()
    if not log then return end
    log[#log + 1] = entry
    while #log > KEEP do table.remove(log, 1) end
end

local function screenSize()
    if type(GetPhysicalScreenSize) == "function" then
        local ok, width, height = pcall(GetPhysicalScreenSize)
        if ok and width then return width, height end
    end
    return nil, nil
end

local function cvar(name)
    if C_CVar and C_CVar.GetCVar then return C_CVar.GetCVar(name) end
    return GetCVar and GetCVar(name)
end

local function setCVar(name, value)
    if value == nil then return end
    if C_CVar and C_CVar.SetCVar then pcall(C_CVar.SetCVar, name, value) return end
    if SetCVar then pcall(SetCVar, name, value) end
end

-- ---------------------------------------------------------------- il giro

local run   -- quello in corso: coda, esiti, cosa rimettere com'era

-- Gli esiti dello scatto. Un client che non avesse questi eventi darebbe
-- errore a registrarli: allora si scatta e si va avanti senza sapere l'esito.
local events = CreateFrame("Frame")
local hasEvents = pcall(events.RegisterEvent, events, "SCREENSHOT_SUCCEEDED")
pcall(events.RegisterEvent, events, "SCREENSHOT_FAILED")

local function finish()
    tidy()
    local before = run.before
    setCVar("screenshotFormat", before.format)
    setCVar("screenshotQuality", before.quality)
    local UI = Addon.UI
    if UI and UI.frame then
        UI.selectedProfession = before.profession
        if UI.frame.searchBox and before.search ~= nil then UI.frame.searchBox:SetText(before.search) end
        if UI.RefreshProfessionButtons and UI.frame:IsShown() then UI:RefreshProfessionButtons() end
        if before.mainShown then
            if not UI.frame:IsShown() then UI:Toggle() end
        elseif UI.frame:IsShown() then
            UI.frame:Hide()
        end
    end
    local f = craftFrame()
    if f then
        window():SetTab(before.tab)
        if before.craftShown then f:Show() else f:Hide() end
    end
    local text = string.format("%d taken", run.taken)
    if #run.skipped > 0 then text = text .. ", skipped: " .. table.concat(run.skipped, "; ") end
    say(text .. ". /reload to save where the windows were.")
    run = nil
end

local nextScene

local function shoot(scene, frames)
    if not run then return end
    GameTooltip:Hide()
    if ActionStatus and ActionStatus.Hide then ActionStatus:Hide() end
    local rects = {}
    for label, frame in pairs(frames) do rects[label] = rectOf(frame) end
    local width, height = screenSize()
    local uiWidth, uiHeight = UIParent:GetWidth(), UIParent:GetHeight()
    run.pending = {
        scene = scene.name, at = time(), char = UnitName("player"), rects = rects,
        screen = width and { width, height } or nil,
        ui = uiWidth and uiHeight and { math.floor(uiWidth + 0.5), math.floor(uiHeight + 0.5) } or nil,
    }
    if not hasEvents then
        Screenshot()
        record(run.pending)
        run.pending = nil
        run.taken = run.taken + 1
        Addon:ScheduleTimer(nextScene, GAP)
        return
    end
    local token = {}
    run.token = token
    Screenshot()
    Addon:ScheduleTimer(function()
        if run and run.token == token then
            run.pending, run.token = nil, nil
            run.skipped[#run.skipped + 1] = scene.name .. " (no screenshot)"
            nextScene()
        end
    end, WAIT)
end

events:SetScript("OnEvent", function(_, event)
    if not (run and run.pending) then return end
    local entry = run.pending
    run.pending, run.token = nil, nil
    if event == "SCREENSHOT_SUCCEEDED" then
        record(entry)
        run.taken = run.taken + 1
    else
        run.skipped[#run.skipped + 1] = entry.scene .. " (screenshot failed)"
    end
    Addon:ScheduleTimer(nextScene, GAP)
end)

nextScene = function()
    if not run then return end
    run.index = run.index + 1
    local scene = run.scenes[run.index]
    if not scene then finish() return end
    if InCombatLockdown() then
        run.skipped[#run.skipped + 1] = scene.name .. " (in combat)"
        nextScene()
        return
    end
    local ready = scene.ready()
    if ready ~= true then
        run.skipped[#run.skipped + 1] = scene.name .. " (" .. tostring(ready) .. ")"
        nextScene()
        return
    end
    tidy()
    local ok, frames, settle, problem = pcall(scene.setup, run.arg)
    if not ok or not frames then
        run.skipped[#run.skipped + 1] = scene.name .. " (" .. tostring(ok and problem or frames) .. ")"
        nextScene()
        return
    end
    say(scene.name .. ": " .. scene.about)
    Addon:ScheduleTimer(function() shoot(scene, frames) end, settle or SETTLE)
end

local function start(scenes, arg)
    if run then say("already running") return end
    if InCombatLockdown() then say("not in combat") return end
    if not (window() and shopping() and Addon.OrderStore) then say("the craft orders module is not loaded") return end
    window():CreateFrame()
    local UI = Addon.UI
    run = {
        scenes = scenes, arg = arg, index = 0, taken = 0, skipped = {},
        before = {
            format = cvar("screenshotFormat"), quality = cvar("screenshotQuality"),
            mainShown = UI and UI.frame and UI.frame:IsShown() or false,
            search = UI and (UI.recipeSearchText or ""),
            profession = UI and UI.selectedProfession,
            craftShown = craftFrame():IsShown(), tab = window().tab,
        },
    }
    setCVar("screenshotFormat", "png")
    setCVar("screenshotQuality", "10")
    nextScene()
end

SLASH_RRSHOTS1 = "/rrshots"
SlashCmdList.RRSHOTS = function(input)
    local name, rest = (input or ""):match("^%s*(%S*)%s*(.-)%s*$")
    name = (name or ""):lower()
    if name == "list" then
        for _, scene in ipairs(SCENES) do
            local ready = scene.ready()
            say(string.format("%s - %s%s", scene.name, scene.about,
                ready == true and "" or ("  |cff9d9d9d(" .. tostring(ready) .. ")|r")))
        end
        return
    end
    if name == "" then
        start(SCENES)
        return
    end
    local scene = findScene(name)
    if not scene then say("no scene '" .. name .. "': /rrshots list") return end
    start({ scene }, rest ~= "" and rest or nil)
end
